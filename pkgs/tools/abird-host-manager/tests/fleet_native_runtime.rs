use std::fs;
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use abird_host_manager::programs::clear_git_repository_environment;
use age::secrecy::ExposeSecret;

#[path = "../src/test_support.rs"]
mod test_support;
use test_support::write_executable;

/// Throwaway `ssh-ed25519` key pair generated for this test suite only. The
/// manager derives the public line in-process, so the private key must parse as
/// real OpenSSH material.
const BOOTSTRAP_ED25519_PRIVATE_KEY: &str = "\
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCQnHU3VS3K3jkmnEaaHFcozUvZy0zS0EPn5jUATg1rBAAAAKhIj7rISI+6
yAAAAAtzc2gtZWQyNTUxOQAAACCQnHU3VS3K3jkmnEaaHFcozUvZy0zS0EPn5jUATg1rBA
AAAEDkzBKB91su4AW3mj8r2WxzSKJZZ1qA3qqCn2jB5vqr0ZCcdTdVLcreOSacRpocVyjN
S9nLTNLQQ+fmNQBODWsEAAAAH2FiaXJkLWhvc3QtbWFuYWdlciB0ZXN0IGZpeHR1cmUBAg
MEBQY=
-----END OPENSSH PRIVATE KEY-----
";

/// A base64 line from the fixture private key body.
const BOOTSTRAP_ED25519_PRIVATE_KEY_MARKER: &str = "QyNTUxOQAAACCQnHU3VS3K3jkmnEaaHFco";

/// Base64 body of the public line derived in-process from the fixture private
/// key. Key material must never reach an SSH argv.
const BOOTSTRAP_ED25519_PUBLIC_KEY_BODY: &str =
    "AAAAC3NzaC1lZDI1NTE5AAAAIJCcdTdVLcreOSacRpocVyjNS9nLTNLQQ+fmNQBODWsE";

/// A `git` command that ignores the ambient repository environment, so a test
/// repository is never re-resolved onto the caller's checkout.
fn git_command() -> Command {
    let mut command = Command::new("git");
    clear_git_repository_environment(&mut command);
    command
}

fn run(command: &mut Command) -> String {
    let output = command.output().unwrap();
    assert!(
        output.status.success(),
        "command failed: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    String::from_utf8(output.stdout).unwrap().trim().to_owned()
}

fn git(root: &Path, args: &[&str]) -> String {
    run(git_command().arg("-C").arg(root).args(args))
}

/// A test temp root short enough for OpenSSH control paths.
///
/// The native fleet materializes SSH control sockets in a transport directory
/// beside the repository, and OpenSSH rejects control paths at or above 108
/// bytes. The Nix build sandbox runs the suite with a `TMPDIR` deep enough that
/// the default `tempfile` root can cross that limit, so anchor the suite to a
/// short `/tmp` prefix instead.
fn tempdir() -> tempfile::TempDir {
    tempfile::Builder::new()
        .prefix("nb-")
        .tempdir_in("/tmp")
        .expect("create short-lived test directory")
}

fn control_paths(log: &str) -> Vec<String> {
    log.split_whitespace()
        .filter_map(|token| {
            token
                .trim_matches(['\'', '"'])
                .strip_prefix("ControlPath=")
                .filter(|path| path.starts_with('/'))
                .map(str::to_owned)
        })
        .collect()
}

/// Synthetic SSH tests must return a launcher receipt, not bare Nix stdout.
fn mock_build_receipt(tools: &Path) {
    let script = tools.join("mock-build-receipt");
    write_executable(
        &script,
        r#"#!/bin/sh
set -eu
input="$(cat)"
payload="$(printf '%s\n' "$input" | sed -n "/^done <<.*NIXBOT_ARGV/,/^NIXBOT_ARGV$/p")"
nonce="$(printf '%s\n' "$payload" | sed -n '9p' | base64 -d)"
derivation="$(printf '%s\n' "$payload" | sed -n '10p' | base64 -d)"
test "${#nonce}" -eq 32
case "$derivation" in /nix/store/*.drv) ;; *) exit 93 ;; esac
result="$(printf '%s\n' "$1" | base64 -w0)"
printf 'abird-build-result-v1\t%s\t%s\t0\t%s\n' "$nonce" "$derivation" "$result"
"#,
    )
    .unwrap();
}

#[test]
fn owned_ci_uses_ordinary_operator_preprocessing_before_receiver_admission() {
    let directory = tempdir();
    let forbidden = directory.path().join("preprocessing-probe");
    let log = directory.path().join("effects");
    write_executable(
        &forbidden,
        "#!/bin/sh\nprintf 'unexpected\\n' >> \"$OWNED_UNEXPECTED_EFFECTS\"\nexit 91\n",
    )
    .unwrap();
    for (program, prefix) in [
        (env!("CARGO_BIN_EXE_abird-host-manager"), vec!["fleet"]),
        (env!("CARGO_BIN_EXE_nixbot"), vec![]),
    ] {
        let output = Command::new(program)
            .args(prefix)
            .args([
                "build",
                "--ci-trigger",
                "--strategy=agent",
                "--dirty-staged",
            ])
            .env_clear()
            .env("HOME", directory.path())
            .env("PATH", directory.path())
            .env("ABIRD_HOST_MANAGER_GIT", &forbidden)
            .env("ABIRD_HOST_MANAGER_NIX", &forbidden)
            .env("NIXBOT_GIT", &forbidden)
            .env("NIXBOT_NIX", &forbidden)
            .env("OWNED_UNEXPECTED_EFFECTS", &log)
            .current_dir(directory.path())
            .output()
            .unwrap();
        assert!(!output.status.success());
        // Only the forwarding caller enters ordinary Git preparation. This
        // injected failure stops it before inventory evaluation or SSH delivery.
        assert!(String::from_utf8_lossy(&output.stderr).contains("locate fleet repository"));
        assert!(log.exists());
    }
}

#[test]
fn managed_workflow_clones_before_loading_inventory_and_pins_overlay_absence() {
    let temporary = tempdir();
    let seed = temporary.path().join("seed");
    fs::create_dir_all(seed.join("hosts")).unwrap();
    fs::write(seed.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    fs::write(seed.join("hosts/nixbot.nix"), "{ hosts.app = {}; }\n").unwrap();
    // A sibling appearing only after clone must not become operator input.
    fs::write(
        seed.join("hosts/nixbot.override.nix"),
        "throw \"not local\"\n",
    )
    .unwrap();
    run(git_command().args(["init", "-q"]).arg(&seed));
    git(&seed, &["config", "user.name", "Fleet Test"]);
    git(&seed, &["config", "user.email", "fleet@example.invalid"]);
    git(&seed, &["config", "commit.gpgsign", "false"]);
    git(&seed, &["add", "."]);
    git(&seed, &["commit", "-qm", "fixture"]);
    let revision = git(&seed, &["rev-parse", "HEAD"]);

    let nix = temporary.path().join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts/nixbot.nix'*) printf '%s\n' '{"hosts":{"app":{}}}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();

    for (name, program, prefix) in [
        ("compat", env!("CARGO_BIN_EXE_nixbot"), [].as_slice()),
        (
            "canonical",
            env!("CARGO_BIN_EXE_abird-host-manager"),
            ["fleet"].as_slice(),
        ),
    ] {
        for (case, extra, error) in [
            ("implicit", [].as_slice(), None),
            ("managed", [].as_slice(), None),
            ("disabled", ["--no-override"].as_slice(), None),
            (
                "missing-inventory",
                ["--config", "missing.nix", "--no-override"].as_slice(),
                Some("deploy config not found:"),
            ),
            (
                "missing-overlay",
                ["--config-override", "missing.override.nix"].as_slice(),
                Some("--config-override does not name a file:"),
            ),
        ] {
            let root = temporary.path().join(format!("{name}-{case}"));
            fs::create_dir(&root).unwrap();
            let mirror = root.join("mirror");
            let log = root.join("nix.log");
            let output = Command::new(program)
                .args(prefix)
                .args([
                    "build",
                    "--host",
                    "app",
                    "--build-host",
                    "local",
                    "--route=default",
                ])
                .arg("--repo-path")
                .arg(&mirror)
                .arg("--repo-url")
                .arg(&seed)
                .args(extra)
                .current_dir(&root)
                .env(
                    "NIXBOT_EXECUTOR_KIND",
                    if case == "managed" {
                        "managed"
                    } else {
                        "developer"
                    },
                )
                .env("ABIRD_HOST_MANAGER_NIX", &nix)
                .env("NATIVE_FLEET_NIX_LOG", &log)
                .env("NIXBOT_HOST_LOCAL_LOCK_PATH", root.join("lock.d"))
                .env("NIXBOT_RUNTIME_WORK_ROOT", root.join("runtime"))
                .env("NIXBOT_RUNTIME_FALLBACK_ROOT", root.join("fallback"))
                .env("NIXBOT_DIAG_KEEP_ROOT", root.join("diagnostics"))
                .env_remove("NIXBOT_REPO_ROOT")
                .env_remove("NIXBOT_REPO_WORKTREE_ROOT")
                .env_remove("ABIRD_HOST_MANAGER_CONFIG_OVERRIDE")
                .env_remove("NIXBOT_CONFIG_OVERRIDE_PATH")
                .env_remove("SSH_ORIGINAL_COMMAND")
                .output()
                .unwrap();
            let stderr = String::from_utf8_lossy(&output.stderr);
            if let Some(error) = error {
                assert!(!output.status.success(), "{name}/{case}: {stderr}");
                assert!(stderr.contains(error), "{name}/{case}: {stderr}");
                assert!(!log.exists(), "invalid inputs must not reach Nix");
            } else {
                assert!(output.status.success(), "{name}/{case}: {stderr}");
                let commands = fs::read_to_string(&log).unwrap();
                assert!(commands.contains("/repo/hosts/nixbot.nix"), "{commands}");
                assert!(!commands.contains("override.nix"), "{commands}");
                assert!(commands.contains("build --print-out-paths"), "{commands}");
            }
            if case == "missing-overlay" {
                assert!(!mirror.exists(), "invalid overlay must fail before clone");
            } else {
                assert_eq!(git(&mirror, &["rev-parse", "HEAD"]), revision);
                assert_eq!(git(&mirror, &["status", "--porcelain=v1"]), "");
                let worktrees = git(&mirror, &["worktree", "list", "--porcelain"]);
                assert_eq!(worktrees.matches("worktree ").count(), 1, "{worktrees}");
            }
        }
    }
}

#[test]
fn compatibility_build_runs_the_native_evaluate_and_build_pipeline() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let log = temporary.path().join("nix.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(
        repository.join("hosts.nix"),
        "{ hosts.app = { target = \"127.0.0.1\"; groups = [ \"all\" ]; }; }\n",
    )
    .unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "hosts.nix", "flake.nix"]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf 'argv=%s env=%s\n' "$*" "${NIX_SSHOPTS:-}" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"target":"127.0.0.1","groups":["all"]}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();

    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env_remove("ABIRD_HOST_MANAGER_CONFIG_OVERRIDE")
        .env_remove("NIXBOT_CONFIG_OVERRIDE_PATH")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let progress = String::from_utf8_lossy(&output.stderr);
    assert!(progress.contains("● Build systems · 1 host"), "{progress}");
    assert!(progress.contains("✓ Build systems · 1 host"), "{progress}");
    assert!(progress.contains("Summary · build · success"), "{progress}");
    let host_summary = progress
        .lines()
        .find(|line| line.trim_start().starts_with("app  built [b"))
        .expect("host outcome and timing share one summary line");
    assert!(host_summary.ends_with(']'), "{host_summary}");
    assert!(!host_summary.contains("not run"), "{host_summary}");
    assert!(!progress.contains("Host phase durations"));
    assert!(!progress.contains("/nix/store/aaaaaaaa-system.drv"));

    let commands = fs::read_to_string(&log).unwrap();
    assert!(commands.contains("eval --json --file"), "{commands}");
    assert!(
        commands.contains(".#nixbot.plans --apply builtins.attrNames"),
        "{commands}"
    );
    assert!(
        commands.contains(".#nixbot.plans.app.drvPath"),
        "{commands}"
    );
    assert!(commands.contains("build --print-out-paths"), "{commands}");

    let verbose = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
            "--verbose",
            "--prefix-host-logs",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env(
            "NIXBOT_RUNTIME_WORK_ROOT",
            temporary.path().join("runtime-verbose"),
        )
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback-verbose"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics-verbose"),
        )
        .output()
        .unwrap();
    assert!(
        verbose.status.success(),
        "{}",
        String::from_utf8_lossy(&verbose.stderr)
    );
    let verbose_log = String::from_utf8_lossy(&verbose.stderr);
    assert!(
        verbose_log.contains("[build plan app out] /nix/store/aaaaaaaa-system.drv"),
        "{verbose_log}"
    );

    let github = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
            "--log-format",
            "github-actions",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env(
            "NIXBOT_RUNTIME_WORK_ROOT",
            temporary.path().join("runtime-gh"),
        )
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback-gh"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics-gh"),
        )
        .output()
        .unwrap();
    assert!(
        github.status.success(),
        "{}",
        String::from_utf8_lossy(&github.stderr)
    );
    let github_log = String::from_utf8_lossy(&github.stderr);
    assert!(
        github_log.contains("::group::Build systems · 1 host"),
        "{github_log}"
    );
    assert!(github_log.contains("::endgroup::"), "{github_log}");
}

#[test]
fn deploy_skips_an_external_host_without_a_native_build_plan() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let log = temporary.path().join("nix.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf 'argv=%s\n' "$*" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"groups":["all"]},"external":{"groups":["all"],"deploy":"skip"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build --print-out-paths /nix/store/aaaaaaaa-system.drv^out') printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();

    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--hosts=app,external",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
            "--dry",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();

    let progress = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{progress}");
    assert!(
        progress.contains("◇ build plan external · skipped"),
        "{progress}"
    );
    assert!(!progress.contains("✗ build plan external"), "{progress}");
    assert!(progress.contains("external · skip"), "{progress}");
    for (phase, position) in [
        ("Build systems", "phase 1/5"),
        ("Snapshot generations", "phase 2/5"),
        ("Acquire deployment artifacts", "phase 3/5"),
        ("Deploy systems", "phase 4/5"),
        ("Verify deployment health", "phase 5/5"),
    ] {
        assert!(
            progress.contains(&format!("{phase} · 2 hosts · {position}")),
            "{progress}"
        );
    }
    assert!(progress.contains("Phases:"), "{progress}");
    assert!(
        progress.contains("Verify deployment health · ok"),
        "{progress}"
    );
    let commands = fs::read_to_string(&log).unwrap();
    assert!(
        commands.contains(".#nixbot.plans.app.drvPath"),
        "{commands}"
    );
    assert!(!commands.contains("plans.external"), "{commands}");
}

#[test]
fn use_repo_script_reexecutes_the_rust_app_from_the_exact_worktree() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let log = temporary.path().join("nix.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    fs::write(repository.join(".gitignore"), "*.override.nix\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf 'cwd=%s abird=%s nixbot=%s executor=%s argv=%s\n' "$PWD" \
  "${ABIRD_HOST_MANAGER_CONFIG_OVERRIDE-<unset>}" \
  "${NIXBOT_CONFIG_OVERRIDE_PATH-<unset>}" \
  "${NIXBOT_EXECUTOR_KIND-<unset>}" "$*" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{"hosts":{"app":{"groups":["all"]}},"config":{}}' ;;
  *'--file '*'override.nix'*) printf '{}\n' ;;
  'run .#nixbot -- prepare '*)
    shift 3
    # Prove exclusion before handing off to any child version.
    lock_status=0
    flock -n -E 42 "$NIXBOT_HOST_LOCAL_LOCK_PATH" true || lock_status=$?
    test "$lock_status" = "$FLEET_TEST_LOCK_STATUS"
    exec timeout 10 "$FLEET_TEST_NIXBOT" "$@"
    ;;
  'run .#nixbot -- build '*)
    # A real intervening lock holder may clean shared state during handoff.
    timeout 10 "$FLEET_TEST_NIXBOT" clean all >&2
    test -f flake.nix
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build --print-out-paths /nix/store/aaaaaaaa-system.drv^out') printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let runtime = temporary.path().join("runtime");
    fs::create_dir_all(runtime.join("run-stale")).unwrap();
    let mut prepare = Command::new(env!("CARGO_BIN_EXE_nixbot"));
    prepare
        .current_dir(&repository)
        .args([
            "prepare",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--use-repo-script",
            "--build-host",
            "local",
            "--dry",
        ])
        .env_remove("NIXBOT_SKIP_GLOBAL_LOCK")
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("FLEET_TEST_NIXBOT", env!("CARGO_BIN_EXE_nixbot"))
        .env("FLEET_TEST_LOCK_STATUS", "42")
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env("TMPDIR", temporary.path())
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env("NIXBOT_RUNTIME_WORK_ROOT", &runtime)
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        );
    let output = prepare.output().unwrap();
    let progress = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{progress}");
    assert!(runtime.join("run-stale").exists());
    let revision = git(&repository, &["rev-parse", "--short=8", "HEAD"]);
    assert!(
        progress.contains(&format!("Source: {revision}\nHost-local lock: acquired\n")),
        "{progress}"
    );
    assert!(!progress.contains("Host-local lock: waiting"), "{progress}");
    let skipped = prepare
        .arg("--skip-global-lock")
        .env("FLEET_TEST_LOCK_STATUS", "0")
        .output()
        .unwrap();
    let progress = String::from_utf8_lossy(&skipped.stderr);
    assert!(skipped.status.success(), "{progress}");
    assert!(
        progress.contains(&format!("Source: {revision}\nHost-local lock: skipped\n")),
        "{progress}"
    );

    let commands = fs::read_to_string(&log).unwrap();
    let reexec = commands
        .lines()
        .find(|line| line.contains("argv=run .#nixbot -- prepare"))
        .unwrap();
    assert!(reexec.contains("/repo"), "{reexec}");
    assert!(reexec.contains("--use-repo-script"), "{reexec}");
    assert!(reexec.contains("abird=<unset>"), "{reexec}");
    assert!(reexec.contains("nixbot=<unset>"), "{reexec}");
    assert!(reexec.contains("executor=developer"), "{reexec}");
    assert!(
        !reexec.contains("--strategy"),
        "implicit auto keeps old argv: {reexec}"
    );

    // Relative explicit overlays are pinned before the worktree becomes the
    // child cwd; inherited overlay variables cannot be re-resolved there.
    fs::write(repository.join("operator.override.nix"), "{}\n").unwrap();
    let relative = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--known-hosts",
            "known_hosts",
            "--config-override=literal",
            "--use-repo-script",
            "--config-override",
            "operator.override.nix",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("FLEET_TEST_NIXBOT", env!("CARGO_BIN_EXE_nixbot"))
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env("ABIRD_HOST_MANAGER_CONFIG_OVERRIDE", "abird.override.nix")
        .env("NIXBOT_CONFIG_OVERRIDE_PATH", "nixbot.override.nix")
        .env("NIXBOT_STRATEGY", "legacy")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(
        relative.status.success(),
        "{}",
        String::from_utf8_lossy(&relative.stderr)
    );
    assert!(!runtime.join("run-stale").exists());
    let commands = fs::read_to_string(&log).unwrap();
    let reexec = commands
        .lines()
        .rfind(|line| line.contains("argv=run .#nixbot -- build"))
        .unwrap();
    assert!(
        reexec.contains(&format!(
            "--known-hosts known_hosts --config-override=literal --use-repo-script --config-override operator.override.nix --config-override {}/operator.override.nix --sha {} --strategy legacy",
            repository.display(),
            git(&repository, &["rev-parse", "HEAD"]).trim()
        )),
        "{reexec}"
    );
    assert!(reexec.contains("abird=<unset>"), "{reexec}");
    assert!(reexec.contains("nixbot=<unset>"), "{reexec}");

    // The implicit sibling is frozen from the source checkout too; it is not
    // rediscovered in the detached worktree.
    fs::write(repository.join("hosts.override.nix"), "{}\n").unwrap();
    let implicit = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--use-repo-script",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("FLEET_TEST_NIXBOT", env!("CARGO_BIN_EXE_nixbot"))
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(
        implicit.status.success(),
        "{}",
        String::from_utf8_lossy(&implicit.stderr)
    );
    let commands = fs::read_to_string(&log).unwrap();
    let reexec = commands
        .lines()
        .rfind(|line| line.contains("argv=run .#nixbot -- build"))
        .unwrap();
    assert!(
        reexec.contains(&format!(
            "--config-override {}/hosts.override.nix",
            repository.display()
        )),
        "{reexec}"
    );
    assert!(reexec.contains("abird=<unset>"), "{reexec}");
    assert!(reexec.contains("nixbot=<unset>"), "{reexec}");
}

#[test]
fn interrupt_stops_a_running_build_process_group_and_preserves_exit_status() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{"hosts":{"app":{"groups":["all"]}},"config":{}}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) sleep 30 ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let started = Instant::now();
    let child = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
        ])
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local-lock"),
        )
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    std::thread::sleep(Duration::from_millis(1500));
    let signalled = Instant::now();
    // SAFETY: the child pid is live and belongs to this test.
    assert_eq!(unsafe { libc::kill(child.id() as i32, libc::SIGINT) }, 0);
    let output = child.wait_with_output().unwrap();
    assert_eq!(output.status.code(), Some(130), "{output:?}");
    // The first SIGINT must cancel the in-flight build promptly, not merely
    // before the overall deadline.
    assert!(
        signalled.elapsed() < Duration::from_secs(2),
        "interrupt response took {:?}",
        signalled.elapsed()
    );
    assert!(started.elapsed() < Duration::from_secs(5));
    let progress = String::from_utf8_lossy(&output.stderr);
    assert!(progress.contains("Interrupt received"), "{progress}");
    assert!(progress.contains("app · build · interrupted"), "{progress}");
    assert!(
        progress.contains("◇ Build systems · 1 host · phase 1/1 · interrupted"),
        "{progress}"
    );
    assert!(
        progress.contains("Summary · build · interrupted"),
        "{progress}"
    );
    assert!(progress.contains("app  interrupted"), "{progress}");
    assert!(!progress.contains("app  fail build"), "{progress}");
    assert!(!progress.contains("✗ "), "{progress}");
}

#[test]
fn parallel_build_failure_keeps_the_host_label() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "hosts.nix", "flake.nix"]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"groups":["all"]},"db":{"groups":["all"]}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app","db"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  *'.#nixbot.plans.db.drvPath') printf '%s\n' '/nix/store/bbbbbbbb-system.drv' ;;
  *'/nix/store/aaaaaaaa-system.drv'*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *'/nix/store/bbbbbbbb-system.drv'*) echo 'synthetic db build failure' >&2; exit 42 ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();

    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--hosts=all",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host=local",
            "--build-jobs=2",
        ])
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(!output.status.success());
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("build db"), "{stderr}");
    assert!(stderr.contains("synthetic db build failure"), "{stderr}");
    assert_eq!(stderr.matches("✗ Build systems").count(), 1, "{stderr}");
    assert!(!stderr.contains("Command stopped"), "{stderr}");
}

#[test]
fn acquire_copies_across_deployment_levels_before_the_first_host_finishes() {
    let temporary = tempdir();
    let repo = temporary.path().join("repo");
    let tools = temporary.path().join("tools");
    fs::create_dir_all(&repo).unwrap();
    fs::create_dir(&tools).unwrap();
    fs::write(repo.join("hosts.nix"), "{ hosts = {}; }").unwrap();
    fs::write(repo.join("flake.nix"), "{ outputs = _: {}; }").unwrap();
    git(&repo, &["init", "-q"]);
    git(&repo, &["add", "."]);
    git(
        &repo,
        &[
            "-c",
            "user.name=Fixture",
            "-c",
            "user.email=test@example.invalid",
            "-c",
            "commit.gpgsign=false",
            "commit",
            "-qm",
            "fixture",
        ],
    );

    // With the old wave barrier the parent times out: only the child's
    // simulated copy can release it. No SSH or Nix command reaches a host.
    let gate = temporary.path().join("overlap");
    run(Command::new("mkfifo").arg(&gate));
    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) echo '{}' ;;
  *'--file '*'hosts.nix'*) echo '{"hosts":{
    "slow":{"target":"slow.invalid"},
    "child":{"target":"child.invalid","parent":"slow","parentSettleCommand":"settle-child"}
  }}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') echo '["slow","child"]' ;;
  *'.#nixbot.plans.'*'.drvPath') echo /nix/store/aaaaaaaa-system.drv ;;
  build*) echo /nix/store/aaaaaaaa-nixos-system-test ;;
  copy*'@slow.invalid '*) timeout 5 sh -c 'read -r msg < "$GATE"; echo "$msg" > "$GATE.proof"' ;;
  copy*'@child.invalid '*) test -f "$GATE.ready" && timeout 5 sh -c 'echo child > "$GATE"' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    write_executable(
        &tools.join("ssh"),
        r#"#!/bin/sh
set -eu
input=$(cat)
case "$*" in
  *'@slow.invalid'*)
    if printf '%s\n' "$input" | grep -Fx "$(printf settle-child | base64)" >/dev/null; then
      touch "$GATE.ready"
    fi ;;
esac
"#,
    )
    .unwrap();
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repo)
        .args([
            "prepare",
            "--hosts=slow,child",
            "--jobs=2",
            "--jobs-per-domain=2",
            "--build-host=local",
            "--config=hosts.nix",
            "--no-override",
        ])
        .env(
            "PATH",
            format!("{}:{}", tools.display(), std::env::var("PATH").unwrap()),
        )
        .env("GATE", gate)
        .env("ABIRD_HOST_MANAGER_NIX", nix)
        .env("NIXBOT_HOST_LOCAL_LOCK_PATH", temporary.path().join("lock"))
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("run"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env("NIXBOT_DIAG_KEEP_ROOT", temporary.path().join("diag"))
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(
        fs::read_to_string(temporary.path().join("overlap.proof")).unwrap(),
        "child\n"
    );
}

#[test]
fn dry_deploy_builds_the_plan_without_contacting_deploy_targets() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let log = temporary.path().join("nix.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "hosts.nix", "flake.nix"]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{"hosts":{"app":{}},"config":{}}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  build*'/nix/store/aaaaaaaa-system.drv^out'*) printf '%s\n' '/nix/store/bbbbbbbb-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(&ssh, "#!/bin/sh\necho unexpected-ssh >&2\nexit 99\n").unwrap();

    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--dry",
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &log)
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let commands = fs::read_to_string(log).unwrap();
    assert!(commands.lines().any(|line| {
        line.starts_with("build ") && line.contains("/nix/store/aaaaaaaa-system.drv^out")
    }));
}

#[test]
fn remote_build_holds_gc_lease_and_returns_verified_closure_to_local_store() {
    const SSH: &str = "copy --from ssh-ng://root@10.10.30.80 /nix/store/bbbbbbbb-system";
    const CACHE: &str =
        "copy --option require-sigs true --from http://builder:5000 /nix/store/bbbbbbbb-system";
    const VERIFY: &str = "--offline --quiet store verify --no-contents --no-trust --recursive /nix/store/bbbbbbbb-system";
    for (case, success, expected) in [
        ("ssh-success", true, &[SSH, VERIFY][..]),
        ("signature", true, &[SSH, CACHE, VERIFY][..]),
        ("cache-failure", false, &[SSH, CACHE][..]),
        ("ssh-failure", false, &[SSH][..]),
        ("later-error", false, &[SSH][..]),
        ("malformed-path", false, &[SSH][..]),
    ] {
        remote_build_copyback_case(case, success, expected);
    }
}

fn remote_build_copyback_case(case: &str, success: bool, expected: &[&str]) {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let nix_log = temporary.path().join("nix.log");
    let ssh_log = temporary.path().join("ssh.log");
    let ssh_count = temporary.path().join("ssh.count");
    let keyscan_log = temporary.path().join("ssh-keyscan.log");
    let runtime_root = temporary.path().join("dev/shm/nixbot");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "hosts.nix", "flake.nix"]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf 'argv=%s env=%s\n' "$*" "${NIX_SSHOPTS:-}" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{},"edge":{"target":"z.gap3.ai","proxyCommand":"cloudflared access ssh --hostname %h"},"builder":{"target":"10.10.30.80","proxyJump":"edge"}},"config":{"controller":"builder","transferBroker":"builder","builders":["builder"],"registries":{"nix":{"host":"builder","url":"http://builder:5000"}}}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'copy --from ssh-ng://'* )
    # Reject a dependency, not the root that the cache must supply.
    rejected="error: cannot add path '/nix/store/cccccccccccccccccccccccccccccccc-dep' because it lacks a signature by a trusted key"
    case "$COPYBACK_CASE" in
      ssh-success) ;;
      signature|cache-failure) printf 'error:\n       … copying a store closure\n       %s\n\n' "$rejected" >&2; exit 1 ;;
      ssh-failure) echo 'error: SSH connection refused' >&2; exit 1 ;;
      later-error) printf '%s\nerror: SSH connection refused\n' "$rejected" >&2; exit 1 ;;
      malformed-path) echo "error: cannot add path '/nix/store/cccccccc-dep' because it lacks a signature by a trusted key" >&2; exit 1 ;;
    esac ;;
  'copy --option require-sigs true --from http://builder:5000 '*)
    [ "$COPYBACK_CASE" != cache-failure ] || { echo 'error: cache unavailable' >&2; exit 1; } ;;
  'copy --to '*|*'store verify'*) ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    mock_build_receipt(&tools);
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
count=0
[ ! -f "$NATIVE_FLEET_SSH_COUNT" ] || count=$(cat "$NATIVE_FLEET_SSH_COUNT")
count=$((count + 1))
printf '%s\n' "$count" > "$NATIVE_FLEET_SSH_COUNT"
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in
  *nixbot-build-lease*hold*)
    printf '%s\n' READY
    while read -r command; do
      [ "$command" = PING ] || exit 2
      printf 'PONG\n'
    done
    exit 0
    ;;
esac
case "$count" in
  2) mock-build-receipt /nix/store/bbbbbbbb-system ;;
  *) cat >/dev/null ;;
esac
"#,
    )
    .unwrap();
    let ssh_keyscan = tools.join("ssh-keyscan");
    write_executable(
        &ssh_keyscan,
        "#!/bin/sh\nset -eu\nprintf '%s\\n' \"$*\" >> \"$NATIVE_FLEET_KEYSCAN_LOG\"\nexit 93\n",
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "builder",
        ])
        .env("PATH", &path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &nix_log)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NATIVE_FLEET_SSH_COUNT", &ssh_count)
        .env("NATIVE_FLEET_KEYSCAN_LOG", &keyscan_log)
        .env("COPYBACK_CASE", case)
        .env("NIXBOT_SSH_CONNECT_TIMEOUT_SECS", "42")
        .env("NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS", "9")
        .env("NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX", "2")
        .env("NIXBOT_RUNTIME_WORK_ROOT", &runtime_root)
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert_eq!(
        output.status.success(),
        success,
        "{case}: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    // One lease holder and one realization, even when the copy is rejected.
    assert_eq!(
        fs::read_to_string(&ssh_count).unwrap().trim(),
        "2",
        "{case}"
    );
    assert!(
        !keyscan_log.exists(),
        "a routed deploy must not launch ssh-keyscan"
    );
    let nix_commands = fs::read_to_string(&nix_log).unwrap();
    assert!(nix_commands.contains("copy --to ssh-ng://root@10.10.30.80"));
    let copyback: Vec<_> = nix_commands
        .lines()
        .filter_map(|line| line.strip_prefix("argv=")?.split_once(" env="))
        .map(|(argv, _)| argv)
        .filter(|argv| argv.contains(" --from ") || argv.contains("store verify"))
        .collect();
    assert_eq!(copyback, expected, "{case}: {nix_commands}");
    assert!(nix_commands.contains("ConnectTimeout=42"));
    assert!(nix_commands.contains("ServerAliveInterval=9"));
    assert!(nix_commands.contains("ServerAliveCountMax=2"));
    assert!(nix_commands.contains("ProxyCommand="));
    assert!(nix_commands.contains("/nix-proxy-"));
    assert!(!nix_commands.contains("cloudflared access ssh --hostname z.gap3.ai"));
    let ssh_commands = fs::read_to_string(&ssh_log).unwrap();
    assert_eq!(ssh_commands.matches("root@10.10.30.80").count(), 2);
    // Every routed connection trusts the host key on first use instead of a
    // separate pre-scan of the first hop.
    assert!(ssh_commands.contains("StrictHostKeyChecking=accept-new"));
    assert!(ssh_commands.contains("nixbot-build-lease"));
    assert!(ssh_commands.contains("/run/current-system/sw/bin/flock"));
    assert!(ssh_commands.contains("/nix/var/nix"));
    assert!(!ssh_commands.contains("abird-nix-build-lease"));
    let paths = control_paths(&format!("{nix_commands}\n{ssh_commands}"));
    assert!(!paths.is_empty(), "no SSH ControlPath was emitted");
    for path in paths {
        assert!(
            path.len() < 108,
            "ControlPath is too long ({} bytes): {path}",
            path.len()
        );
        assert!(path.starts_with(runtime_root.to_str().unwrap()), "{path}");
        assert!(path.contains("/run-"), "{path}");
        assert!(path.contains("/t-"), "{path}");
        assert_eq!(
            Path::new(&path)
                .file_name()
                .unwrap()
                .to_string_lossy()
                .len(),
            23,
            "{path}"
        );
    }
}

#[test]
fn parallel_remote_builds_share_semantic_lease_authority_with_materialized_identity() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let nix_log = temporary.path().join("nix.log");
    let ssh_log = temporary.path().join("ssh.log");
    let encrypted_key = repository.join("builder.key.age");
    let age_identity = temporary.path().join("age-identity");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    let recipient = age::x25519::Identity::generate();
    fs::write(
        &encrypted_key,
        age::encrypt(&recipient.to_public(), b"PRIVATE-KEY-FIXTURE\n").unwrap(),
    )
    .unwrap();
    fs::write(&age_identity, recipient.to_string().expose_secret()).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf 'argv=%s env=%s\n' "$*" "${NIX_SSHOPTS:-}" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app-a":{"groups":["all"]},"app-b":{"groups":["all"]},"edge":{"target":"z.gap3.ai","proxyCommand":"cloudflared access ssh --hostname %h"},"builder":{"target":"10.10.30.80","key":"builder.key.age","proxyJump":"edge"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app-a","app-b"]' ;;
  *'.#nixbot.plans.app-a.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  *'.#nixbot.plans.app-b.drvPath') printf '%s\n' '/nix/store/bbbbbbbb-system.drv' ;;
  copy*|*'store verify'*) ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    mock_build_receipt(&tools);
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
previous=
for argument in "$@"; do
  if [ "$previous" = -i ]; then
    printf 'IDENTITY %s %s\n' "$argument" "$(cat "$argument")" >> "$NATIVE_FLEET_SSH_LOG"
  fi
  previous=$argument
done
case "$*" in
  *nixbot-build-lease*hold*)
    printf '%s\n' READY
    while read -r command; do
      [ "$command" = PING ] || exit 2
      printf 'PONG\n'
    done
    exit 0
    ;;
esac
case "$*" in
  *'-O exit'*) cat >/dev/null; exit 0 ;;
  *) mock-build-receipt /nix/store/cccccccc-system ;;
esac
"#,
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--hosts=app-a,app-b",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host=builder",
            "--build-jobs=2",
            "--age-key-file",
            age_identity.to_str().unwrap(),
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &nix_log)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(output.status.success(), "{stderr}");
    assert!(
        !stderr.contains("builder lease authority changed"),
        "{stderr}"
    );
    let ssh_commands = fs::read_to_string(&ssh_log).unwrap();
    assert_eq!(ssh_commands.matches("nixbot-build-lease").count(), 1);
    assert_eq!(
        ssh_commands
            .lines()
            .filter(|line| line.contains("nixbot-build-lease") && line.contains("hold"))
            .count(),
        1,
        "{ssh_commands}"
    );
    let materialized = fs::read_to_string(&ssh_log).unwrap();
    // The in-binary decryptor replaces the external `age` program, so the only
    // remaining observation is what `ssh` receives: a materialized identity path
    // under the runtime work root whose plaintext is the encrypted fixture.
    let mut paths = materialized
        .split_whitespace()
        .filter(|token| token.contains("/key-builder-"))
        .map(|token| token.trim_matches(['\'', '"']).to_owned())
        .collect::<Vec<_>>();
    paths.sort_unstable();
    paths.dedup();
    assert_eq!(paths.len(), 2, "one materialized identity per build lane");
    assert!(
        paths
            .iter()
            .all(|path| path.contains("/t-") && path.ends_with("/key-builder-primary")),
        "{materialized}"
    );

    let mut identities = materialized
        .lines()
        .filter_map(|line| line.strip_prefix("IDENTITY "))
        .map(|line| line.split_once(' ').unwrap())
        .collect::<Vec<_>>();
    identities.sort_unstable();
    identities.dedup();
    assert_eq!(identities.len(), 2, "{materialized}");
    assert!(
        identities
            .iter()
            .all(|(_, contents)| *contents == "PRIVATE-KEY-FIXTURE"),
        "{materialized}"
    );
}

#[test]
fn remote_disconnect_aborts_native_admission_without_replay_or_deploy() {
    for (action, code, concurrency) in [
        ("build", 255, 1),
        ("build", 124, 2),
        ("deploy", 255, 2),
        ("deploy", 1, 1),
    ] {
        let temporary = tempdir();
        let repository = temporary.path().join("repository");
        let tools = temporary.path().join("tools");
        let effects = temporary.path().join("effects");
        let diagnostics = temporary.path().join("diagnostics");
        fs::create_dir_all(&repository).unwrap();
        fs::create_dir_all(&tools).unwrap();
        fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
        fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
        run(git_command().args(["init", "-q"]).arg(&repository));
        git(&repository, &["config", "user.name", "Fleet Test"]);
        git(
            &repository,
            &["config", "user.email", "fleet@example.invalid"],
        );
        git(&repository, &["config", "commit.gpgsign", "false"]);
        git(&repository, &["add", "."]);
        git(&repository, &["commit", "-qm", "fixture"]);
        let nix = tools.join("nix");
        write_executable(&nix, r#"#!/bin/sh
set -eu
printf 'NIX %s\n' "$*" >> "$FLEET_EFFECTS"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app-a":{},"app-b":{},"app-c":{},"app-d":{},"builder":{"target":"192.0.2.80"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '["app-a","app-b","app-c","app-d"]\n' ;;
  *'.drvPath') printf '/nix/store/aaaaaaaa-system.drv\n' ;;
  'copy --to '*) ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#).unwrap();
        write_executable(
            &tools.join("ssh"),
            r#"#!/bin/sh
set -eu
case "$*" in
  *nixbot-build-lease*hold*)
    printf 'READY\n'
    while read -r command; do
      [ "$command" = PING ] || exit 2
      printf 'PONG\n'
    done
    exit 0
    ;;
  *'-O exit'*) exit 0 ;;
esac
cat >/dev/null
printf 'REALIZE\n' >> "$FLEET_EFFECTS"
printf 'partial-native-output\n'
printf 'Nix daemon disconnected unexpectedly; original-evidence\n' >&2
exit "$FLEET_CLIENT_EXIT"
"#,
        )
        .unwrap();
        let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
            .current_dir(&repository)
            .args([
                action,
                "--hosts=app-a,app-b,app-c,app-d",
                "--config",
                "hosts.nix",
                "--no-override",
                "--build-host=builder",
                &format!("--build-jobs={concurrency}"),
            ])
            .env(
                "PATH",
                format!(
                    "{}:{}",
                    tools.display(),
                    std::env::var("PATH").unwrap_or_default()
                ),
            )
            .env("ABIRD_HOST_MANAGER_NIX", &nix)
            .env("FLEET_EFFECTS", &effects)
            .env("FLEET_CLIENT_EXIT", code.to_string())
            .env("NIXBOT_BUILD_PLAN_CACHE", "0")
            .env(
                "NIXBOT_HOST_LOCAL_LOCK_PATH",
                temporary.path().join("host-local.lock.d"),
            )
            .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
            .env(
                "NIXBOT_RUNTIME_FALLBACK_ROOT",
                temporary.path().join("fallback"),
            )
            .env("NIXBOT_DIAG_KEEP_ROOT", &diagnostics)
            .output()
            .unwrap();
        let stderr = String::from_utf8_lossy(&output.stderr);
        assert!(
            !output.status.success(),
            "{action}/{code}/{concurrency}: {stderr}"
        );
        assert!(stderr.contains("build unconfirmed"), "{stderr}");
        assert!(stderr.contains("build not started"), "{stderr}");
        assert!(!stderr.contains("fail build"), "{stderr}");
        assert!(stderr.contains("may still be running"), "{stderr}");
        let effects = fs::read_to_string(effects).unwrap();
        let realizations = effects.lines().filter(|line| *line == "REALIZE").count();
        assert!((1..=concurrency).contains(&realizations), "{effects}");
        assert!(!effects.contains("copy --from"), "{effects}");
        assert!(!effects.contains("store verify"), "{effects}");

        let mut pending = vec![diagnostics];
        let mut evidence = String::new();
        while let Some(directory) = pending.pop() {
            for entry in fs::read_dir(directory).unwrap() {
                let entry = entry.unwrap();
                if entry.file_type().unwrap().is_dir() {
                    pending.push(entry.path());
                } else if entry.file_name().to_string_lossy().ends_with(".log") {
                    evidence.push_str(&fs::read_to_string(entry.path()).unwrap());
                }
            }
        }
        assert!(evidence.contains("partial-native-output"), "{evidence}");
        assert!(evidence.contains("original-evidence"), "{evidence}");
    }
}

#[test]
fn remote_builder_derivation_copy_failure_keeps_the_raw_evidence() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let ssh_log = temporary.path().join("ssh.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"groups":["all"]},"builder":{"target":"10.10.30.80"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '["app"]\n' ;;
  *'.#nixbot.plans.app.drvPath') printf '/nix/store/aaaaaaaa-system.drv\n' ;;
  copy*)
    echo "ControlPath too long ('/very/long/control/socket' >= 108 bytes)" >&2
    exit 1
    ;;
  'build '*|*'store verify'*) ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in
  *nixbot-build-lease*hold*)
    printf '%s\n' READY
    while read -r command; do
      [ "$command" = PING ] || exit 2
      printf 'PONG\n'
    done
    exit 0
    ;;
esac
cat >/dev/null
exit 0
"#,
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "build",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host=builder",
        ])
        .env("PATH", path)
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(!output.status.success());
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        stderr.contains("remote build derivation copy failed"),
        "{stderr}"
    );
    assert!(stderr.contains("ControlPath too long"), "{stderr}");
    assert!(stderr.contains("108 bytes"), "{stderr}");
}

#[test]
fn forced_bootstrap_streams_keys_and_keeps_deploy_on_the_operator_route() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let ssh_log = temporary.path().join("ssh.log");
    let ssh_stdin_log = temporary.path().join("ssh.stdin");
    let ssh_count = temporary.path().join("ssh.count");
    let bootstrap = temporary.path().join("bootstrap.key");
    let operator = temporary.path().join("operator.key");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(&bootstrap, BOOTSTRAP_ED25519_PRIVATE_KEY).unwrap();
    fs::write(&operator, "OPERATOR-FIXTURE\n").unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"target":"host.invalid","knownHosts":"host.invalid ssh-ed25519 AAAA"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
count=0
[ ! -f "$NATIVE_FLEET_SSH_COUNT" ] || count=$(cat "$NATIVE_FLEET_SSH_COUNT")
count=$((count + 1))
printf '%s\n' "$count" > "$NATIVE_FLEET_SSH_COUNT"
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
cat >> "$NATIVE_FLEET_SSH_STDIN_LOG"
if [ "$count" -eq 4 ]; then
  exit 1
fi
"#,
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--bootstrap",
            "--bootstrap-key",
            bootstrap.to_str().unwrap(),
            "--operator-user",
            "operator",
            "--operator-key",
            operator.to_str().unwrap(),
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NATIVE_FLEET_SSH_STDIN_LOG", &ssh_stdin_log)
        .env("NATIVE_FLEET_SSH_COUNT", &ssh_count)
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(!output.status.success());
    assert_eq!(fs::read_to_string(ssh_count).unwrap().trim(), "5");
    let commands = fs::read_to_string(ssh_log).unwrap();
    assert_eq!(
        commands
            .lines()
            .filter(|line| line.contains("operator@host.invalid"))
            .count(),
        5
    );
    assert_eq!(
        commands
            .lines()
            .filter(|line| line.contains("-O exit"))
            .count(),
        1
    );
    assert!(!commands.contains("root@host.invalid"));
    // The private key body and the public line derived in-process from it only
    // travel over stdin, never through an SSH argv.
    assert!(!commands.contains(BOOTSTRAP_ED25519_PRIVATE_KEY_MARKER));
    assert!(!commands.contains(BOOTSTRAP_ED25519_PUBLIC_KEY_BODY));
    let streamed = fs::read_to_string(&ssh_stdin_log).unwrap();
    assert!(streamed.contains(BOOTSTRAP_ED25519_PRIVATE_KEY_MARKER));
    assert!(
        streamed.contains(&format!(
            "ssh-ed25519 {BOOTSTRAP_ED25519_PUBLIC_KEY_BODY} abird-host-manager test fixture"
        )),
        "{streamed}"
    );
}

#[test]
fn automatic_transport_uses_forced_command_evidence_before_operator_fallback() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let ssh_log = temporary.path().join("ssh.log");
    let bootstrap = temporary.path().join("bootstrap.key");
    let operator = temporary.path().join("operator.key");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(&bootstrap, "UNUSED-BOOTSTRAP-FIXTURE\n").unwrap();
    fs::write(&operator, "OPERATOR-FIXTURE\n").unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '%s\n' '{"hosts":{"app":{"target":"host.invalid","knownHosts":"host.invalid ssh-ed25519 AAAA"}},"config":{}}'
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in
  *'/run/current-system/sw/bin/nixbot check-bootstrap'*) exit 0 ;;
  *'root@host.invalid'*) echo 'Permission denied (publickey).' >&2; exit 255 ;;
  *'operator@host.invalid'*) cat >/dev/null; exit 1 ;;
  *) exit 92 ;;
esac
"#,
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--bootstrap-key",
            bootstrap.to_str().unwrap(),
            "--operator-user",
            "operator",
            "--operator-key",
            operator.to_str().unwrap(),
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NIXBOT_TRANSPORT_RETRY_ATTEMPTS", "1")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(!output.status.success());
    let commands = fs::read_to_string(ssh_log).unwrap();
    let operational = commands
        .lines()
        .filter(|line| !line.contains("-O exit"))
        .collect::<Vec<_>>();
    assert_eq!(operational.len(), 3, "{commands}");
    assert!(
        commands
            .lines()
            .next()
            .unwrap()
            .contains("root@host.invalid")
    );
    assert!(commands.contains("/run/current-system/sw/bin/nixbot check-bootstrap"));
    assert!(
        commands
            .lines()
            .rev()
            .find(|line| !line.contains("-O exit"))
            .unwrap()
            .contains("operator@host.invalid")
    );
    assert!(!commands.contains("UNUSED-BOOTSTRAP-FIXTURE"));
}

#[test]
fn failed_trimmed_route_retries_the_complete_configured_proxy_chain() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let ssh_log = temporary.path().join("ssh.log");
    let ssh_count = temporary.path().join("ssh.count");
    let keyscan_log = temporary.path().join("ssh-keyscan.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let current_user = run(Command::new("id").arg("-un"));
    // Keep the fixture hermetic: the packaged Nix test environment does not
    // include the `hostname` executable, while localhost is always part of the
    // manager's self-target evidence.
    let current_host = "localhost";
    let inventory = format!(
        r#"{{"hosts":{{"relay":{{"target":"{current_host}","user":"{current_user}","knownHosts":"{current_host} ssh-ed25519 AAAA"}},"app":{{"target":"app.invalid","user":"root","proxyJump":"relay","knownHosts":"app.invalid ssh-ed25519 AAAA","groups":["all"]}}}},"config":{{}}}}"#
    );
    let nix = tools.join("nix");
    write_executable(
        &nix,
        format!(
            r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{{}}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{}';;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app","relay"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/aaaaaaaa-system' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
            inventory
        ),
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in *'-O exit'*) exit 0;; esac
count=0
[ ! -f "$NATIVE_FLEET_SSH_COUNT" ] || count=$(cat "$NATIVE_FLEET_SSH_COUNT")
count=$((count + 1))
printf '%s\n' "$count" > "$NATIVE_FLEET_SSH_COUNT"
cat >/dev/null
if [ "$count" -eq 1 ]; then
  echo 'Connection refused' >&2
  exit 255
fi
if [ "$count" -eq 2 ]; then
  case "$*" in *'ProxyCommand='*) exit 0;; esac
fi
exit 1
"#,
    )
    .unwrap();
    let ssh_keyscan = tools.join("ssh-keyscan");
    write_executable(
        &ssh_keyscan,
        "#!/bin/sh\nset -eu\nprintf '%s\\n' \"$*\" >> \"$NATIVE_FLEET_KEYSCAN_LOG\"\nexit 93\n",
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NATIVE_FLEET_SSH_COUNT", &ssh_count)
        .env("NATIVE_FLEET_KEYSCAN_LOG", &keyscan_log)
        .env("NIXBOT_LOCAL_SELF_TARGET", "on")
        .env("NIXBOT_TRANSPORT_RETRY_ATTEMPTS", "1")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(!output.status.success());
    let commands = fs::read_to_string(ssh_log).unwrap();
    let operational = commands
        .lines()
        .filter(|line| !line.contains("-O exit"))
        .collect::<Vec<_>>();
    assert!(operational.len() >= 3, "{commands}");
    assert!(!operational[0].contains("ProxyCommand="), "{commands}");
    assert!(
        operational[0].contains("StrictHostKeyChecking=accept-new"),
        "the trimmed direct route must trust on first use: {commands}"
    );
    assert!(
        !keyscan_log.exists(),
        "a direct route must not launch ssh-keyscan"
    );
    assert!(operational[1].contains("ProxyCommand="), "{commands}");
    assert!(operational[1].contains(current_host), "{commands}");
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(stderr.contains("Logs kept at:"), "{stderr}");
    let retained = fs::read_dir(temporary.path().join("diagnostics"))
        .unwrap()
        .next()
        .unwrap()
        .unwrap()
        .path();
    let commands_dir = retained.join("commands");
    let entries = fs::read_dir(&commands_dir)
        .map(|dir| {
            dir.filter_map(|entry| entry.ok())
                .map(|entry| entry.file_name().to_string_lossy().into_owned())
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    let probe_name = entries
        .iter()
        .find(|name| {
            name.starts_with("primary-connectivity-probe") && name.ends_with(".stderr.log")
        })
        .cloned()
        .unwrap_or_else(|| {
            panic!(
                "no probe diagnostics in {}: {entries:?}",
                commands_dir.display()
            )
        });
    let probe_error = fs::read_to_string(commands_dir.join(probe_name)).unwrap();
    assert_eq!(probe_error, "Connection refused\n");
}

#[test]
fn local_self_target_deploy_uses_an_isolated_known_hosts_file() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let nix_log = temporary.path().join("nix.log");
    let ssh_log = temporary.path().join("ssh.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let current_user = run(Command::new("id").arg("-un"));
    let inventory = format!(
        r#"{{"hosts":{{"app":{{"target":"localhost","user":"{current_user}","groups":["all"]}}}},"config":{{}}}}"#
    );
    let nix = tools.join("nix");
    write_executable(
        &nix,
        format!(
            r#"#!/bin/sh
set -eu
printf 'argv=%s env=%s\n' "$*" "${{NIX_SSHOPTS:-}}" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{{}}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{inventory}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build '*) printf '%s\n' '/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-app' ;;
  *) : ;;
esac
"#
        ),
    )
    .unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in *'-O exit'*) exit 0;; esac
cat >/dev/null
exit 0
"#,
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args([
            "deploy",
            "--host",
            "app",
            "--config",
            "hosts.nix",
            "--no-override",
            "--build-host",
            "local",
            // The snapshot phase runs the absolute target tool
            // `/run/current-system/sw/bin/readlink`, which only exists on a
            // real NixOS host, not in the Nix build sandbox. Disabling
            // rollback skips that phase while still exercising the local
            // `ssh-ng://` copy that this test is about.
            "--no-rollback",
        ])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_NIX_LOG", &nix_log)
        .env("NATIVE_FLEET_SSH_LOG", &ssh_log)
        .env("NIXBOT_BUILD_PLAN_CACHE", "0")
        .env("NIXBOT_LOCAL_SELF_TARGET", "on")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();

    // A local (self) target still pushes over `ssh-ng://`, so `accept-new`
    // must be paired with an isolated known-hosts file rather than the
    // operator's ambient trust store.
    let nix_commands = fs::read_to_string(&nix_log).unwrap();
    let copy = nix_commands
        .lines()
        .find(|line| line.contains("argv=copy ") && line.contains("--to ssh-ng://"))
        .unwrap_or_else(|| {
            panic!(
                "no ssh-ng copy captured: {nix_commands}\nstderr: {}",
                String::from_utf8_lossy(&output.stderr)
            )
        });
    assert!(copy.contains("UserKnownHostsFile="), "{copy}");
    assert!(copy.contains("StrictHostKeyChecking=accept-new"), "{copy}");
    assert!(
        copy.contains(&format!("--to ssh-ng://{current_user}@localhost")),
        "{copy}"
    );
    assert!(
        copy.contains(&format!(
            "UserKnownHostsFile={}",
            temporary.path().display()
        )),
        "the isolated pin file must live under the run directory: {copy}"
    );
    assert!(!copy.contains("ControlMaster=auto"), "{copy}");
    assert!(copy.contains("ControlPath=none"), "{copy}");
    assert!(
        !ssh_log.exists(),
        "a local self-target must not spawn ssh: {}",
        ssh_log.display()
    );
}

/// Real native workflow, with only the builder, target and local Nix substituted.
fn remote_distribution_command(root: &Path, action: &str, peer_ssh: &str) -> Command {
    let repository = root.join("repository");
    let tools = root.join("tools");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_NIX_LOG"
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*)
    printf '{"hosts":{"app":{"target":"app.invalid","user":"root","port":2222,"operatorUser":"operator","knownHosts":"app.invalid ssh-ed25519 AAAA","groups":["all"]},"builder":{"target":"builder.invalid","knownHosts":"builder.invalid ssh-ed25519 AAAA"}},"config":%s}\n' "$FLEET_CONFIG"
    ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app"]' ;;
  *'.#nixbot.plans.app.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'copy --to ssh-ng://root@builder.invalid /nix/store/aaaaaaaa-system.drv') ;;
  'copy '*) exec "$FIXTURE/relay-copy" "$@" ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    mock_build_receipt(&tools);
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        r#"#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$NATIVE_FLEET_SSH_LOG"
case "$*" in
  *'-O exit'*) exit 0 ;;
  *'builder.invalid'*nixbot-build-lease*hold*)
    printf '%s\n' READY
    while read -r command; do
      [ "$command" = PING ] || exit 2
      printf 'PONG\n'
    done
    ;;
  *' -- root@builder.invalid '*bash' -s')
    input=$(cat)
    case "$input" in
      *"$(printf nixbot-build-lease | base64)"*) printf '%s\n' "$input" | mock-build-receipt "$CLOSURE" ;;
    esac ;;
  *) exec "$FIXTURE/peer-ssh" "$@" ;;
esac
"#,
    )
    .unwrap();
    write_executable(&root.join("peer-ssh"), peer_ssh).unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let mut command = Command::new(env!("CARGO_BIN_EXE_nixbot"));
    command
        .current_dir(&repository)
        .args([
            action,
            "--host=app",
            "--config=hosts.nix",
            "--no-override",
            "--build-host=builder",
        ])
        .env_clear()
        .env("HOME", root)
        .env("PATH", path)
        .env("FIXTURE", root)
        .env(
            "CLOSURE",
            "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-nixos-system-app",
        )
        .env("FLEET_CONFIG", "{}")
        .env("ABIRD_HOST_MANAGER_NIX", nix)
        .env("NATIVE_FLEET_NIX_LOG", root.join("nix.log"))
        .env("NATIVE_FLEET_SSH_LOG", root.join("ssh.log"))
        .env("NIXBOT_TRANSPORT_RETRY_ATTEMPTS", "1")
        .env("NIXBOT_RUNTIME_WORK_ROOT", root.join("runtime"))
        .env("NIXBOT_RUNTIME_FALLBACK_ROOT", root.join("fallback"))
        .env("NIXBOT_DIAG_KEEP_ROOT", root.join("diagnostics"))
        .env("NIXBOT_HOST_LOCAL_LOCK_PATH", root.join("host-local-lock"));
    command
}

#[test]
fn local_relay_preserves_primary_target_failure_instead_of_using_operator_fallback() {
    let temporary = tempdir();
    let root = temporary.path();
    let output = remote_distribution_command(root, "deploy", r#"#!/bin/sh
set -eu
cat >/dev/null
case "$*" in
  *'root@app.invalid'*) echo 'Permission denied (publickey).' >&2; exit 255 ;;
  *'operator@app.invalid'*) printf '%s\n' /nix/store/cccccccccccccccccccccccccccccccc-nixos-system-app ;;
  *) exit 92 ;;
esac
"#)
        .args(["--build-host-deploy-mode=local-copy", "--build-cache-url=http://cache.invalid"])
        .output()
        .unwrap();
    assert!(!output.status.success());
    let ssh_commands = fs::read_to_string(root.join("ssh.log")).unwrap();
    let operational = ssh_commands
        .lines()
        .filter(|line| !line.contains("-O exit"))
        .collect::<Vec<_>>();
    // Snapshot probing may use the operator fallback, but distribution and
    // admission must both stay on the primary target.
    assert_eq!(
        operational
            .iter()
            .filter(|line| line.contains("root@app.invalid"))
            .count(),
        3,
        "{}\n{}",
        ssh_commands,
        String::from_utf8_lossy(&output.stderr)
    );
    assert_eq!(
        operational
            .iter()
            .filter(|line| line.contains("operator@app.invalid"))
            .count(),
        1,
        "{ssh_commands}"
    );
    let nix_commands = fs::read_to_string(root.join("nix.log")).unwrap();
    assert!(!nix_commands.contains("--from http://cache.invalid"));
    assert!(!nix_commands.contains("--to ssh-ng://root@app.invalid"));
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        stderr.contains("primary deploy target app is unavailable"),
        "{stderr}"
    );
}

/// Run: `cargo test -p abird-host-manager --test fleet_native_runtime auto_cache_owner_relay`
#[test]
fn auto_cache_owner_relay_retries_only_cache_connectivity() {
    // Foreground `ssh -D` stand-in. Re-enter this test binary so the sandbox
    // needs neither Python nor a socket utility. No remote command is executed.
    if let Some(socket) = std::env::var_os("FLEET_TEST_OWNER_SOCKET") {
        let _listener = std::os::unix::net::UnixListener::bind(socket).unwrap();
        std::thread::sleep(Duration::from_secs(30)); // normally killed at end of transfer
        return;
    }

    const PEER_SSH: &str = r#"#!/bin/sh
set -eu
case " $* " in
  *' -D '*)
    echo owner-forward >> "$FIXTURE/events"
    case " $* " in *' -f '*) exit 92 ;; esac
    case " $* " in *' -NT '*) ;; *) exit 92 ;; esac
    while [ "$1" != -D ]; do shift; done
    test "$#" -eq 4
    test "$3" = --
    test "$4" = root@builder.invalid
    case "$2" in "$FIXTURE/runtime/"*) ;; *) exit 92 ;; esac
    test "$(stat -c %a "${2%/*}")" = 700
    printf '%s\n' "$2" > "$FIXTURE/socket"
    export FLEET_TEST_OWNER_SOCKET="$2"
    exec "$TEST_EXE" --exact auto_cache_owner_relay_retries_only_cache_connectivity ;;
  *' -- root@app.invalid '*) ;;
  *) echo unexpected-peer >> "$FIXTURE/events"; exit 92 ;;
esac
# Inspect the framed remote argv, not just the outer `ssh ... bash -s`.
argv=$(sed -n '/^done <<.*NIXBOT_ARGV/,/^NIXBOT_ARGV$/{ /^done <</d; /^NIXBOT_ARGV$/d; p; }' |
  while IFS= read -r arg; do printf '%s' "$arg" | base64 -d; printf ' '; done)
case "$argv" in
  'nix copy '*"--from $CACHE $CLOSURE ")
    echo target-pull >> "$FIXTURE/events"
    echo "$DIAGNOSTIC" >&2
    exit 1 ;;
  'nix '*"store verify "*"--recursive $CLOSURE ") echo target-verify >> "$FIXTURE/events" ;;
  *systemd-run*nixbot-switch-to-configuration*) echo target-activation >> "$FIXTURE/events" ;;
esac
"#;
    const RELAY_COPY: &str = r#"#!/bin/sh
set -eu
case "$*" in 'copy '*"--from $CACHE --to ssh-ng://root@app.invalid $CLOSURE") ;; *) exit 91 ;; esac
case " ${NIX_SSHOPTS:?} " in *' -p 2222 '*) ;; *) exit 91 ;; esac
if [ -z "${http_proxy:-}" ]; then
  echo local-direct >> "$FIXTURE/events"
  printf '%s\n' "$NIX_SSHOPTS" > "$FIXTURE/target-opts"
  echo "$DIAGNOSTIC" >&2
  exit 1
fi
socket=$(cat "$FIXTURE/socket")
test "$http_proxy" = "socks5h://localhost$socket"
test -S "$socket"
test "$NIX_SSHOPTS" = "$(cat "$FIXTURE/target-opts")"
echo local-via-owner >> "$FIXTURE/events"
"#;
    let cache = "http://cache.invalid:8080/signed";
    let config = serde_json::json!({
        "controller": "builder", "transferBroker": "builder", "builders": ["builder"],
        "registries": {"nix": {"host": "builder", "url": cache}}
    });
    for (case, action, diagnostic) in [
        (
            "timeout",
            "prepare",
            format!(
                "error: unable to download '{cache}/nix-cache-info': Timeout was reached (28) Connection timed out after 15000 milliseconds"
            ),
        ),
        (
            "signature",
            "deploy",
            "error: cannot add path because it lacks a signature by a trusted key".to_owned(),
        ),
    ] {
        let temporary = tempdir();
        let root = temporary.path();
        let mut command = remote_distribution_command(root, action, PEER_SSH);
        write_executable(&root.join("relay-copy"), RELAY_COPY).unwrap();
        if action == "deploy" {
            command.arg("--no-rollback");
        }
        let output = command
            .env("CACHE", cache)
            .env("FLEET_CONFIG", config.to_string())
            .env("DIAGNOSTIC", diagnostic)
            .env("TEST_EXE", std::env::current_exe().unwrap())
            .env("NIXBOT_REMOTE_READ_TIMEOUT_SECS", "5")
            .output()
            .unwrap();
        let stderr = String::from_utf8_lossy(&output.stderr);
        let events = fs::read_to_string(root.join("events")).unwrap_or_default();
        if case == "timeout" {
            assert!(output.status.success(), "{events}\n{stderr}");
            assert_eq!(
                events,
                "target-pull\nlocal-direct\nowner-forward\nlocal-via-owner\ntarget-verify\n"
            );
            let socket = fs::read_to_string(root.join("socket")).unwrap();
            assert!(
                !Path::new(socket.trim_end()).exists(),
                "forward leaked: {socket}"
            );
        } else {
            assert!(!output.status.success(), "{stderr}");
            assert_eq!(events, "target-pull\n", "{stderr}");
            let nix = fs::read_to_string(root.join("nix.log")).unwrap();
            assert!(!nix.contains("--from"), "unexpected local relay: {nix}");
        }
    }
}

#[test]
fn terraform_phase_uses_native_secret_safe_planner_and_executor() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let tofu_log = temporary.path().join("tofu.log");
    fs::create_dir_all(repository.join("tf/cloudflare-dns")).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts.app = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    fs::write(
        repository.join("tf/cloudflare-dns/main.tf"),
        "terraform { backend \"s3\" {} }\n",
    )
    .unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);

    let nix = tools.join("nix");
    write_executable(
        &nix,
        r#"#!/bin/sh
set -eu
case "$*" in
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{"hosts":{"app":{}},"config":{}}' ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
    )
    .unwrap();
    let tofu = tools.join("tofu");
    write_executable(
        &tofu,
        "#!/bin/sh\nset -eu\nprintf '%s\\n' \"$*\" >> \"$NATIVE_FLEET_TOFU_LOG\"\n",
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    let output = Command::new(env!("CARGO_BIN_EXE_nixbot"))
        .current_dir(&repository)
        .args(["tf-dns", "--config", "hosts.nix", "--no-override", "--dry"])
        .env("PATH", path)
        .env(
            "NIXBOT_HOST_LOCAL_LOCK_PATH",
            temporary.path().join("host-local.lock.d"),
        )
        .env("ABIRD_HOST_MANAGER_NIX", &nix)
        .env("NATIVE_FLEET_TOFU_LOG", &tofu_log)
        .env("R2_ACCOUNT_ID", "account")
        .env("R2_STATE_BUCKET", "bucket")
        .env("R2_ACCESS_KEY_ID", "access")
        .env("R2_SECRET_ACCESS_KEY", "backend-secret-value")
        .env("CLOUDFLARE_API_TOKEN", "provider-token-value")
        .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
        .env(
            "NIXBOT_RUNTIME_FALLBACK_ROOT",
            temporary.path().join("fallback"),
        )
        .env(
            "NIXBOT_DIAG_KEEP_ROOT",
            temporary.path().join("diagnostics"),
        )
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let commands = fs::read_to_string(tofu_log).unwrap();
    assert!(commands.lines().any(|line| line.contains(" init ")));
    assert!(commands.lines().any(|line| line.contains(" plan ")));
    assert!(!commands.lines().any(|line| line.contains(" apply ")));
    let visible_output = format!(
        "{}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    assert!(!visible_output.contains("backend-secret-value"));
    assert!(!visible_output.contains("provider-token-value"));
    assert!(!visible_output.contains("Hosts:"), "{visible_output}");
    assert!(!visible_output.contains("Terraform:"), "{visible_output}");
    assert!(
        visible_output.contains("done 1/1 projects"),
        "{visible_output}"
    );
    assert!(
        visible_output.contains("cloudflare-dns · ✓ done"),
        "{visible_output}"
    );
}

#[test]
fn required_host_coverage_is_checked_before_native_build_or_host_effects() {
    let temporary = tempdir();
    let repository = temporary.path().join("repository");
    let tools = temporary.path().join("tools");
    let log = temporary.path().join("effects.log");
    fs::create_dir_all(&repository).unwrap();
    fs::create_dir_all(&tools).unwrap();
    fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
    fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
    run(git_command().args(["init", "-q"]).arg(&repository));
    git(&repository, &["config", "user.name", "Fleet Test"]);
    git(
        &repository,
        &["config", "user.email", "fleet@example.invalid"],
    );
    git(&repository, &["config", "commit.gpgsign", "false"]);
    git(&repository, &["add", "."]);
    git(&repository, &["commit", "-qm", "fixture"]);
    let nix = tools.join("nix");
    write_executable(&nix, r#"#!/bin/sh
set -eu
printf 'nix:%s\n' "$*" >> "$NATIVE_FLEET_EFFECTS_LOG"
case "$*" in
  *'.#custom.deployDependencies'*) printf '%s\n' '{"app":["db"]}' ;;
  *'--file '*'hosts.nix'*) printf '%s\n' '{"hosts":{"app":{},"db":{},"worker":{}},"config":{"deployDepsKey":"custom.deployDependencies"}}' ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '%s\n' '["app","db","worker"]' ;;
  *'.#nixbot.plans.app.drvPath'|*'.#nixbot.plans.db.drvPath') printf '%s\n' '/nix/store/aaaaaaaa-system.drv' ;;
  'build --print-out-paths /nix/store/aaaaaaaa-system.drv^out') printf '%s\n' '/nix/store/bbbbbbbb-system' ;;
  *) echo "unexpected effect: $*" >&2; exit 91 ;;
esac
"#).unwrap();
    let ssh = tools.join("ssh");
    write_executable(
        &ssh,
        "#!/bin/sh\nprintf 'ssh:%s\\n' \"$*\" >> \"$NATIVE_FLEET_EFFECTS_LOG\"\nexit 99\n",
    )
    .unwrap();
    let path = format!(
        "{}:{}",
        tools.display(),
        std::env::var("PATH").unwrap_or_default()
    );
    for (selectors, required, dry, succeeds) in [
        ("app", "app,db", true, true),
        ("app,-db", "app,db", false, false),
        ("app", "worker", false, false),
        ("app", "missing", false, false),
    ] {
        fs::write(&log, "").unwrap();
        let mut command = Command::new(env!("CARGO_BIN_EXE_nixbot"));
        command.current_dir(&repository).args([
            "deploy",
            "--hosts",
            selectors,
            "--require-hosts",
            required,
            "--config",
            "hosts.nix",
            "--no-override",
        ]);
        if dry {
            command.arg("--dry");
        }
        let output = command
            .env("PATH", &path)
            .env(
                "NIXBOT_HOST_LOCAL_LOCK_PATH",
                temporary.path().join("host-local.lock.d"),
            )
            .env("ABIRD_HOST_MANAGER_NIX", &nix)
            .env("NATIVE_FLEET_EFFECTS_LOG", &log)
            .env("NIXBOT_BUILD_PLAN_CACHE", "0")
            .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
            .env(
                "NIXBOT_RUNTIME_FALLBACK_ROOT",
                temporary.path().join("fallback"),
            )
            .env(
                "NIXBOT_DIAG_KEEP_ROOT",
                temporary.path().join("diagnostics"),
            )
            .output()
            .unwrap();
        let stderr = String::from_utf8_lossy(&output.stderr);
        assert_eq!(
            output.status.success(),
            succeeds,
            "{selectors}, {required}: {stderr}"
        );
        let effects = fs::read_to_string(&log).unwrap();
        assert!(effects.contains(".#custom.deployDependencies"), "{effects}");
        assert!(
            !effects.contains(".#nixbot.deployDependencies"),
            "{effects}"
        );
        assert!(!effects.contains("ssh:"), "{effects}");
        if !succeeds {
            assert!(
                !effects.lines().any(|line| line.starts_with("nix:build ")),
                "{effects}"
            );
            assert!(!effects.contains("nixbot.plans"), "{effects}");
            assert!(
                stderr.contains("required") || stderr.contains("Required"),
                "{stderr}"
            );
        } else {
            assert!(
                effects.lines().any(|line| line.starts_with("nix:build ")),
                "{effects}"
            );
            assert!(stderr.contains("2 hosts"), "{stderr}");
        }
    }
}

#[test]
fn native_health_uses_inventory_policy_and_summarizes_rollout_advisories() {
    use abird_host_manager::terminal_style::{TerminalStyle, Tone};
    use base64::Engine as _;

    #[derive(Clone, Copy, Debug)]
    enum Sample {
        Clean,
        UserFailure,
        Advisories,
        AdvisoriesAndUserFailure,
        AdvisoriesAndRollback,
    }
    use Sample::*;

    let system_failures = [
        "first.service loaded failed failed first system failure",
        "second.service loaded failed failed second system failure",
    ];
    for (policy_present, sample) in [
        (true, Clean),
        (false, Clean),
        (true, UserFailure),
        (true, Advisories),
        (true, AdvisoriesAndUserFailure),
        (true, AdvisoriesAndRollback),
    ] {
        let advisories = matches!(
            sample,
            Advisories | AdvisoriesAndUserFailure | AdvisoriesAndRollback
        );
        let user_failure = matches!(sample, UserFailure | AdvisoriesAndUserFailure);
        let expected_success = policy_present && matches!(sample, Clean | Advisories);
        let temporary = tempdir();
        let repository = temporary.path().join("repository");
        let tools = temporary.path().join("tools");
        let log = temporary.path().join("effects.log");
        let health = temporary.path().join("health.records");
        fs::create_dir_all(&repository).unwrap();
        fs::create_dir_all(&tools).unwrap();
        fs::write(repository.join("hosts.nix"), "{ hosts = {}; }\n").unwrap();
        fs::write(repository.join("flake.nix"), "{ outputs = _: {}; }\n").unwrap();
        run(git_command().args(["init", "-q"]).arg(&repository));
        git(&repository, &["config", "user.name", "Fleet Test"]);
        git(
            &repository,
            &["config", "user.email", "fleet@example.invalid"],
        );
        git(&repository, &["config", "commit.gpgsign", "false"]);
        git(&repository, &["add", "."]);
        git(&repository, &["commit", "-qm", "fixture"]);

        let mut inventory = serde_json::json!({
            "hosts": {"app": {
                "target": "ssh-alias.invalid",
                "knownHosts": "ssh-alias.invalid ssh-ed25519 AAAA",
                "groups": ["all"]
            }},
            "config": {}
        });
        if matches!(sample, AdvisoriesAndRollback) {
            // Optional activation is not optional structural health.
            inventory["hosts"]["app"]["deploy"] = "optional".into();
        }
        if policy_present {
            inventory["hosts"]["app"]["healthCheck"] = serde_json::json!({
                "ignore": ["first.service", "second.service"]
            });
        }
        // Only the inventory key owns policy. No host entry matches the SSH
        // hostname, so alias lookup/defaulting cannot satisfy the healthy case.
        let inventory_file = temporary.path().join("inventory.json");
        fs::write(&inventory_file, inventory.to_string()).unwrap();
        let emit =
            |kind: &str, fields: &[&str]| {
                format!(
                    "{}\n",
                    std::iter::once(kind.to_owned())
                        .chain(fields.iter().map(|field| {
                            base64::engine::general_purpose::STANDARD.encode(field)
                        }))
                        .collect::<Vec<_>>()
                        .join("\t")
                )
            };
        let mut records = emit("status-absent", &[]);
        records.push_str(&emit("user", &["app", "1000", "active", "ok", "ok"]));
        records.push_str(&emit(
            "unit",
            &[
                "app",
                "held",
                "app.service",
                "loaded",
                "inactive",
                "dead",
                "no",
                "",
            ],
        ));
        for failure in &system_failures {
            records.push_str(&emit("system-failed", &[failure]));
        }
        if user_failure {
            records.push_str(&emit("user", &["app", "1000", "active", "ok", "ok"]));
            records.push_str(&emit(
                "user-failed",
                &[
                    "app",
                    "first.service loaded failed failed same-name user failure",
                ],
            ));
        }
        for owner in ["", "app"] {
            records.push_str(&emit("ignore-unit", &[owner, "quiet.service"]));
            let failed = "quiet.service loaded failed failed ignored-description";
            if owner.is_empty() {
                records.push_str(&emit("system-failed", &[failed]));
            } else {
                records.push_str(&emit("user-failed", &[owner, failed]));
            }
        }
        if advisories {
            // first.service is also in the inventory ignore list.
            records.push_str(&emit("advisory-unit", &["", "first.service"]));
            records.push_str(&emit("advisory-unit", &["", "worker.service"]));
            records.push_str(&emit(
                "system-transition",
                &["worker.service", "activating/start", "timer"],
            ));
            records.push_str(&emit("advisory-unit", &["app", "reader.service"]));
            for _ in 0..2 {
                records.push_str(&emit(
                    "user-failed",
                    &[
                        "app",
                        "reader.service loaded failed failed raw-must-stay-private",
                    ],
                ));
            }
            records.push_str(&emit("advisory-unit", &["app", "worker.service"]));
            records.push_str(&emit(
                "user-transition",
                &["app", "worker.service", "activating/start-pre", "600"],
            ));
        }
        if matches!(sample, AdvisoriesAndRollback) {
            // Missing state of a required unit is a structural, rollback-eligible failure.
            records.push_str(&emit("expected-unit", &["app", "required.service"]));
        }
        fs::write(&health, records).unwrap();

        let scripts = [
            (
                "nix",
                r#"#!/bin/sh
set -eu
printf 'nix:%s\n' "$*" >> "$NATIVE_HEALTH_LOG"
case "$*" in
  '--version') printf 'nix (Nix) fixture\n' ;;
  *'.#nixbot.deployDependencies'*) printf '{}\n' ;;
  *'--file '*'hosts.nix'*) cat "$NATIVE_HEALTH_INVENTORY" ;;
  *'.#nixbot.plans --apply builtins.attrNames') printf '["app"]\n' ;;
  *'.#nixbot.plans.app.drvPath') printf '/nix/store/aaaaaaaa-nixos-system-app.drv\n' ;;
  *'.#nixosConfigurations.app.config.boot.isContainer') printf 'true\n' ;;
  'build '*) printf '/nix/store/aaaaaaaa-nixos-system-app\n' ;;
  'copy '*) exit 0 ;;
  *) echo "unexpected nix argv: $*" >&2; exit 91 ;;
esac
"#,
            ),
            (
                "ssh",
                r#"#!/bin/sh
set -eu
printf 'ssh:%s\n' "$*" >> "$NATIVE_HEALTH_LOG"
payload=$(cat)
decoded=$(printf '%s\n' "$payload" | {
  framed=0
  while IFS= read -r line; do
    case "$line" in
      "done <<'NIXBOT_ARGV'") framed=1 ;;
      NIXBOT_ARGV) framed=0 ;;
      *)
        if [ "$framed" = 1 ]; then
          printf '%s' "$line" | base64 -d
          printf '\n'
        fi
        ;;
    esac
  done
})
case "$* $decoded" in
  *'/run/current-system/sw/bin/readlink
-f
/run/current-system') printf '/nix/store/bbbbbbbb-nixos-system-app-old\n' ;;
  *'healthcheck_unit()'*)
    printf 'health-collected\n' >> "$NATIVE_HEALTH_LOG"
    printf 'collector-argv:%s\n' "$decoded" >> "$NATIVE_HEALTH_LOG"
    cat "$NATIVE_HEALTH_RECORDS"
    ;;
  *'hold list'*)
    printf 'hold-response\t%s\n' "$(printf '%s' '{"ok":true,"operation":"hold_list","result":{"holds":[{"resource":"service:web","services":[{"scope":"user","user":"app","unit":"app.service"}]}]}}' | base64 -w0)"
    ;;
  *) exit 0 ;;
esac
"#,
            ),
        ];
        for (name, script) in scripts {
            let path = tools.join(name);
            let shell = std::env::var("SHELL").unwrap_or_else(|_| "/bin/sh".into());
            write_executable(
                &path,
                script.replacen("#!/bin/sh", &format!("#!{shell}"), 1),
            )
            .unwrap();
        }
        let path = format!(
            "{}:{}",
            tools.display(),
            std::env::var("PATH").unwrap_or_default()
        );
        let output = Command::new(env!("CARGO_BIN_EXE_abird-host-manager"))
            .current_dir(&repository)
            .args([
                "fleet",
                "deploy",
                "--host",
                "app",
                "--config",
                "hosts.nix",
                "--no-override",
                "--build-host",
                "local",
                "--force",
                "--verbose",
            ])
            .env("PATH", path)
            .env("TERM", "xterm")
            .env_remove("NO_COLOR")
            .env_remove("GITHUB_ACTIONS")
            .env("NIXBOT_FORCE_COLOR", "1")
            .env("ABIRD_HOST_MANAGER_NIX", tools.join("nix"))
            .env("NATIVE_HEALTH_LOG", &log)
            .env("NATIVE_HEALTH_INVENTORY", &inventory_file)
            .env("NATIVE_HEALTH_RECORDS", &health)
            .env("NIXBOT_BUILD_PLAN_CACHE", "0")
            .env("NIXBOT_LOCAL_SELF_TARGET", "off")
            .env(
                "NIXBOT_HOST_LOCAL_LOCK_PATH",
                temporary.path().join("host-local.lock.d"),
            )
            .env("NIXBOT_RUNTIME_WORK_ROOT", temporary.path().join("runtime"))
            .env(
                "NIXBOT_RUNTIME_FALLBACK_ROOT",
                temporary.path().join("fallback"),
            )
            .env(
                "NIXBOT_DIAG_KEEP_ROOT",
                temporary.path().join("diagnostics"),
            )
            .output()
            .unwrap();
        let stderr = String::from_utf8_lossy(&output.stderr);
        assert_eq!(
            output.status.success(),
            expected_success,
            "policy={policy_present} sample={sample:?}: {stderr}"
        );
        let (result, phase_label, host_label, tone) = if !expected_success {
            ("failure", "FAIL", "fail health", Tone::Failure)
        } else if advisories {
            (
                "success with warnings",
                "WARN",
                "health warnings",
                Tone::Warning,
            )
        } else {
            ("success", "ok", "ok", Tone::Success)
        };
        let style = TerminalStyle::from_capabilities(true, false);
        let heading = style.paint(Tone::Emphasis, format!("Summary · deploy · {result}"));
        let (live, summary) = stderr
            .split_once(&heading)
            .unwrap_or_else(|| panic!("{stderr}"));
        let health_row = summary
            .lines()
            .find(|line| line.contains("Verify deployment health"))
            .unwrap();
        assert!(
            health_row.contains(&style.paint(tone, "Verify deployment health")),
            "{health_row}"
        );
        assert!(
            health_row.contains(&format!(" · {phase_label} · ")),
            "{health_row}"
        );
        assert!(!health_row.contains("skipped"), "{health_row}");
        assert!(
            summary.contains(&format!(
                "{}  {}",
                style.paint_host("app"),
                style.paint(tone, host_label)
            )),
            "{summary}"
        );
        assert_eq!(
            summary.contains("rolled back"),
            matches!(sample, AdvisoriesAndRollback),
            "{summary}"
        );
        assert_eq!(
            live.contains("completed with warnings"),
            advisories && expected_success,
            "{live}"
        );
        assert_eq!(
            summary.contains("rollout advisory"),
            advisories,
            "{summary}"
        );
        for scope in ["scope=system", "user=app"] {
            let diagnostic = format!("health ignored · {scope} unit=quiet.service state=failed");
            assert!(live.contains(&diagnostic), "{live}");
        }
        assert!(!summary.contains("quiet.service"), "{summary}");
        assert!(!stderr.contains("ignored-description"), "{stderr}");
        if advisories {
            if expected_success {
                assert!(
                    live.contains(&style.paint(Tone::Warning, "◇ Verify deployment health")),
                    "{live}"
                );
                assert!(!live.contains("app · health ok"), "{live}");
            }
            for detail in [
                "scope=system unit=first.service state=failed",
                "scope=system unit=worker.service state=activating",
                "user=app unit=reader.service state=failed",
                "user=app unit=worker.service state=activating",
            ] {
                let line = format!("rollout advisory · {detail}");
                assert!(
                    summary.contains(&style.paint(Tone::Warning, &line)),
                    "{summary}"
                );
                assert_eq!(summary.matches(detail).count(), 1, "{summary}");
                if expected_success {
                    assert!(live.contains(&format!("app · {line}")), "{live}");
                }
            }
            assert!(!stderr.contains("raw-must-stay-private"), "{stderr}");
        }
        let effects = fs::read_to_string(&log).unwrap();
        assert_eq!(
            effects
                .lines()
                .filter(|line| *line == "health-collected")
                .count(),
            1,
            "{effects}"
        );
        assert!(effects.contains("root@ssh-alias.invalid"), "{effects}");
        assert!(effects.contains("app\tapp.service"), "{effects}");
        if !policy_present {
            for failure in &system_failures {
                assert!(stderr.contains(failure), "{stderr}");
            }
        }
        if user_failure {
            assert!(stderr.contains("same-name user failure"), "{stderr}");
            assert!(
                stderr.contains("post-switch service health failed"),
                "{stderr}"
            );
        }
    }
}
