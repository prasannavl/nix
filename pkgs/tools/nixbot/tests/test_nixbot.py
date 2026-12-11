import json
import os
import signal
import shutil
import subprocess
import tempfile
import textwrap
import time
import unittest
from pathlib import Path


class NixbotScriptMixin:
    @classmethod
    def setUpClass(cls):
        cls.repo_root = Path(__file__).resolve().parents[4]
        cls.script = cls.repo_root / "pkgs/tools/nixbot/nixbot.sh"
        cls.tmp_root = cls.repo_root / "tmp"
        cls.tmp_root.mkdir(exist_ok=True)

    def setUp(self):
        self.work_dir = Path(tempfile.mkdtemp(prefix="nixbot-test.", dir=self.tmp_root))
        self.test_script = self.work_dir / "nixbot-test-source.sh"
        source = self.script.read_text(encoding="utf-8")
        # Relocate the target's generation-owned marker tree in the test copy only.
        self.policy_root = self.work_dir / "rollout-health"
        self.advisory_units = self.policy_root / "advisory/user"
        source = source.replace("/etc/abird/fleet/rollout-health", str(self.policy_root))
        self.test_script.write_text(
            source.replace('\nmain "$@"\n', "\n"),
            encoding="utf-8",
        )

    def tearDown(self):
        shutil.rmtree(self.work_dir)

    def run_script(self, body, *, check=True, env=None):
        full_env = os.environ.copy()
        # Unit tests must not inspect or depend on the workstation's installed
        # host-agent state. Tests that exercise integration provide an exact
        # fake agent explicitly.
        full_env["NIXBOT_HOST_AGENT"] = str(self.work_dir / "missing-host-agent")
        full_env.pop("GITHUB_TOKEN", None)
        full_env.pop("GH_TOKEN", None)
        full_env.update(env or {})
        return subprocess.run(
            [
                "bash",
                "-c",
                textwrap.dedent(
                    f"""
                    set -Eeuo pipefail
                    source {self.test_script}
                    {body}
                    """
                ),
            ],
            cwd=self.repo_root,
            env=full_env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            check=check,
        )

    def assert_activation_lock_is_supervised(self, command):
        self.assertIn("nixbot-activation-lock", command)
        self.assertNotIn(" && flock -w ", command)
        self.assertLess(command.index("systemd-run"), command.index("nixbot-activation-lock"))



class NixbotScriptTest(NixbotScriptMixin, unittest.TestCase):
    def test_json_object_to_bash_map_preserves_scalar_bytes(self):
        values = {
            "text": "  first\\line\nsecond\tline\n\n",
            "empty": "",
            "null": None,
            "port": 2222,
            "flag": False,
        }
        result = self.run_script(
            """
            declare -A fields=([stale]=old)
            json_object_to_bash_map "$JSON_FIELDS" fields
            test -z "${fields[stale]+present}"
            jq -cn --arg text "${fields[text]}" --arg empty "${fields[empty]}" \
              --arg null "${fields[null]}" --arg port "${fields[port]}" \
              --arg flag "${fields[flag]}" \
              '{text:$text,empty:$empty,null:$null,port:$port,flag:$flag}'
            json_object_to_bash_map '{}' fields
            test "${#fields[@]}" -eq 0
            """,
            env={"JSON_FIELDS": json.dumps(values)},
        )
        self.assertEqual(
            {**values, "null": "", "port": "2222", "flag": "false"},
            json.loads(result.stdout),
        )

    def test_json_object_to_bash_map_rejects_unrepresentable_input(self):
        for raw in [
            "", "{", "[]", "null", '{} {}', '{"": "empty key"}',
            '{"nested": {}}', '{"nested": []}',
            '{"nul": "\\u0000"}', '{"\\u0000": "key"}',
        ]:
            with self.subTest(raw=raw):
                result = self.run_script(
                    """
                    declare -A fields=([stale]=old)
                    if json_object_to_bash_map "$JSON_FIELDS" fields; then
                      exit 99
                    fi
                    test "${#fields[@]}" -eq 0
                    """,
                    env={"JSON_FIELDS": raw},
                )
                self.assertIn("jq:", result.stderr)

    def test_ci_connection_preserves_multiline_inventory_fields(self):
        for scope in ["host", "defaults"]:
            for known in [
                "controller.example ssh-ed25519 AAAA",
                "controller.example ssh-ed25519 AAAA\n",
                "controller.example ssh-ed25519 AAAA\ncontroller.example ssh-rsa BBBB\n\n",
            ]:
                with self.subTest(scope=scope, known=known):
                    config = {
                        "hosts": {
                            "controller": {
                                "target": "controller.example", "proxyJump": "gateway",
                            },
                            "gateway": {"target": "gateway.example"},
                        },
                        "config": {"hostDefaults": {
                            "operatorUser": "operator", "operatorKey": "operator.age",
                        }},
                    }
                    owner = (
                        config["hosts"]["controller"] if scope == "host"
                        else config["config"]["hostDefaults"]
                    )
                    owner["knownHosts"] = known
                    result = self.run_script(
                        f"""
                        init_vars
                        NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
                        init_deploy_settings "$INVENTORY_JSON" "" 0
                        CI_TRIGGER_HOST=controller
                        resolve_ci_trigger_connection
                        jq -cn --arg known "$CI_TRIGGER_KNOWN_HOSTS" \
                          --arg command "$CI_TRIGGER_PROXY_COMMAND" \
                          --argjson chain "$CI_TRIGGER_PROXY_CHAIN" \
                          '{{known:$known,command:$command,chain:$chain}}'
                        """,
                        env={"INVENTORY_JSON": json.dumps(config)},
                    )
                    parsed = json.loads(result.stdout)
                    self.assertEqual(known, parsed["known"])
                    self.assertEqual("", parsed["command"])
                    self.assertEqual("gateway", parsed["chain"]["node"])
                    self.assertEqual(
                        "operator@gateway.example", parsed["chain"]["connectTarget"],
                    )
                    self.assertEqual("operator.age", parsed["chain"]["keyPath"])

    def test_deploy_and_role_contexts_preserve_multiline_inventory_fields(self):
        known = "app.example ssh-ed25519 AAAA\napp.example ssh-rsa BBBB\n\n"
        proxy = "  exec tunnel \\\n  --host %h\n"
        config = {
            "hosts": {"app": {
                "target": "app.example", "port": 2222, "proxyCommand": proxy,
            }},
            "config": {"hostDefaults": {
                "knownHosts": known, "key": "deploy.age",
                "operatorUser": "operator", "operatorKey": "operator.age",
                "ageIdentityKey": "identity.age",
            }},
        }
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=1
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            init_deploy_settings "$INVENTORY_JSON" "" 0
            should_use_local_self_target() {{ return 1; }}
            build_deploy_ssh_contexts() {{
              jq -cn --arg port "$3" --arg bootstrapPort "$4" \
                --arg known "$5" --arg chain "$6" --arg proxy "$7" \
                --arg key "$8" --arg operatorKey "$9" \
                '{{port:$port,bootstrapPort:$bootstrapPort,known:$known,chain:$chain,
                  proxy:$proxy,key:$key,operatorKey:$operatorKey}}'
            }}
            prepare_deploy_context app primary-only
            test "$PREP_DEPLOY_AGE_IDENTITY_KEY" = identity.age
            role_target='' role_nix_opts=''
            declare -a role_opts=()
            prepare_role_host_ssh_context app role_target role_opts role_nix_opts
            test "$role_target" = root@app.example
            CI_TRIGGER_HOST=app
            resolve_ci_trigger_connection
            test "$CI_TRIGGER_PROXY_COMMAND" = "$EXPECTED_PROXY"
            """,
            env={"INVENTORY_JSON": json.dumps(config), "EXPECTED_PROXY": proxy},
        )
        expected = {
            "port": "2222", "bootstrapPort": "2222", "known": known,
            "chain": "", "proxy": proxy, "key": "deploy.age", "operatorKey": "operator.age",
        }
        self.assertEqual(
            [expected, expected], [json.loads(line) for line in result.stdout.splitlines()],
        )

    def test_initialization_clears_only_inherited_git_checkout_selectors(self):
        selectors = (
            "GIT_ALTERNATE_OBJECT_DIRECTORIES",
            "GIT_COMMON_DIR",
            "GIT_DIR",
            "GIT_GRAFT_FILE",
            "GIT_IMPLICIT_WORK_TREE",
            "GIT_INDEX_FILE",
            "GIT_NAMESPACE",
            "GIT_OBJECT_DIRECTORY",
            "GIT_PREFIX",
            "GIT_SHALLOW_FILE",
            "GIT_WORK_TREE",
        )
        result = self.run_script(
            f"""
            init_vars
            for variable in {" ".join(selectors)}; do
              test -z "${{!variable+x}}" || exit 1
            done
            printf '%s\n' "$GIT_SSH_COMMAND"
            """,
            env={
                **{selector: "/tmp/inherited-git-selector" for selector in selectors},
                "GIT_SSH_COMMAND": "ssh -o BatchMode=yes",
            },
        )

        self.assertEqual("ssh -o BatchMode=yes\n", result.stdout)

    def test_argument_parsing_normalizes_modes_and_env_overrides(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args \
              --group 'prod ops' \
              --hosts 'web,db -old' \
              --goal boot \
              --build-host builder \
              --build-host-deploy-mode local-copy \
              --build-plan-jobs 2 \
              --build-jobs 3 \
              --deploy-jobs 4 \
              --deploy-jobs-per-domain 2 \
              --verify-jobs 5 \
              --control-plane-first \
              --dry \
              --skip-global-lock \
              --no-rollback \
              --no-verify \
              --prefix-host-logs \
              --log-format plain
            jq -n \
              --arg action "$ACTION" \
              --arg hostAction "$HOST_ACTION" \
              --arg groups "$GROUPS_RAW" \
              --arg hosts "$HOSTS_RAW" \
              --arg goal "$GOAL" \
              --arg buildHost "$BUILD_HOST" \
              --arg buildMode "$BUILD_HOST_DEPLOY_MODE" \
              --arg buildPlanJobs "$BUILD_PLAN_JOBS" \
              --arg buildJobs "$BUILD_JOBS" \
              --arg deployJobs "$NIXBOT_PARALLEL_JOBS" \
              --arg deployJobsPerDomain "$NIXBOT_PARALLEL_JOBS_PER_DOMAIN" \
              --arg verifyJobs "$NIXBOT_VERIFY_JOBS" \
              --arg controlPlaneFirst "$CONTROL_PLANE_FIRST" \
              --arg dry "$DRY_RUN" \
              --arg rollback "$ROLLBACK_ON_FAILURE" \
              --arg verify "$VERIFY_AFTER_DEPLOY" \
              --arg prefix "$FORCE_PREFIX_HOST_LOGS" \
              --arg skipGlobalLock "$SKIP_HOST_LOCAL_ACTION_LOCK" \
              --arg logFormat "$LOG_FORMAT" \
              '{action:$action,hostAction:$hostAction,groups:$groups,hosts:$hosts,goal:$goal,buildHost:$buildHost,buildMode:$buildMode,buildPlanJobs:$buildPlanJobs,buildJobs:$buildJobs,deployJobs:$deployJobs,deployJobsPerDomain:$deployJobsPerDomain,verifyJobs:$verifyJobs,controlPlaneFirst:$controlPlaneFirst,dry:$dry,rollback:$rollback,verify:$verify,prefix:$prefix,skipGlobalLock:$skipGlobalLock,logFormat:$logFormat}'
            """
        )

        parsed = json.loads(result.stdout)
        self.assertEqual(
            {
                "action": "deploy",
                "hostAction": "deploy",
                "groups": "prod ops",
                "hosts": "web,db -old",
                "goal": "boot",
                "buildHost": "builder",
                "buildMode": "local-copy",
                "buildPlanJobs": "2",
                "buildJobs": "3",
                "deployJobs": "4",
                "deployJobsPerDomain": "2",
                "verifyJobs": "5",
                "controlPlaneFirst": "1",
                "dry": "1",
                "rollback": "0",
                "verify": "0",
                "prefix": "1",
                "skipGlobalLock": "1",
                "logFormat": "plain",
            },
            parsed,
        )

    def test_github_token_configures_nix_once_and_survives_reexec(self):
        result = self.run_script(
            """
            unset GITHUB_TOKEN
            export GH_TOKEN=gh_test_token
            export NIX_CONFIG='warn-dirty = false'
            configure_github_nix_access_token
            configure_github_nix_access_token
            printf '%s\n---\n%s\n' "$GITHUB_TOKEN" "$NIX_CONFIG"
            """
        )

        self.assertEqual(
            result.stdout.splitlines(),
            [
                "gh_test_token",
                "---",
                "warn-dirty = false",
                "extra-access-tokens = github.com=gh_test_token",
            ],
        )

    def test_github_token_takes_precedence_over_gh_token(self):
        result = self.run_script(
            """
            export GITHUB_TOKEN=github_test_token
            export GH_TOKEN=gh_test_token
            unset NIX_CONFIG
            configure_github_nix_access_token
            printf '%s\n%s\n' "$GITHUB_TOKEN" "$NIX_CONFIG"
            """
        )

        self.assertEqual(
            result.stdout.splitlines(),
            [
                "github_test_token",
                "extra-access-tokens = github.com=github_test_token",
            ],
        )

    def test_restart_managed_forces_only_host_deploy_change_detection(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            parse_args --restart-managed
            printf '%s|%s|%s\n' "$RESTART_MANAGED" "$NIXBOT_IF_CHANGED" "$TF_IF_CHANGED"
            """
        )

        self.assertEqual("1|0|1", result.stdout.strip())

    def test_removed_ci_first_option_is_rejected(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            parse_args --ci-first
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("Unknown argument: --ci-first", result.stderr)

    def test_restart_managed_rejects_non_deploy_actions(self):
        result = self.run_script(
            """
            init_vars
            ACTION=build
            parse_args --restart-managed
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("--restart-managed requires the run or deploy action", result.stderr)

    def test_restart_managed_rejects_non_activating_goals(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            parse_args --restart-managed --goal boot
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("--restart-managed requires --goal switch or --goal test", result.stderr)

    def test_default_selection_uses_group_policy_and_generic_all_hosts(self):
        result = self.run_script(
            """
            unset NIXBOT_HOSTS
            init_vars
            printf '%s|%s\n' "$GROUPS_RAW" "$HOSTS_RAW"

            apply_config_defaults '{"config":{"defaultGroup":"prod"}}'
            printf '%s|%s\n' "$GROUPS_RAW" "$HOSTS_RAW"

            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --hosts app
            apply_config_defaults '{"config":{"defaultGroup":"prod"}}'
            printf '%s|%s\n' "$GROUPS_RAW" "$HOSTS_RAW"
            """,
        )

        self.assertEqual(["|all", "prod|all", "|app"], result.stdout.splitlines())

    def test_required_hosts_must_be_covered_by_resolved_selection(self):
        for argument in ("--require-hosts ''", "--require-hosts=' , '"):
            with self.subTest(argument=argument):
                empty = self.run_script(
                    f"init_vars\nACTION=deploy\nnormalize_host_action\nparse_args {argument}\n",
                    check=False,
                )
                self.assertNotEqual(0, empty.returncode)
                self.assertIn("--require-hosts cannot be empty", empty.stderr)

        accepted = self.run_script(
            """
            init_vars
            REQUIRED_HOSTS_RAW='app,db'
            validate_required_host_coverage '["app","db","worker"]' '["app","db","worker"]'
            """
        )
        self.assertEqual("", accepted.stderr)

        rejected = self.run_script(
            """
            init_vars
            REQUIRED_HOSTS_RAW='app,db'
            validate_required_host_coverage '["app","worker"]' '["app","db","worker"]'
            """,
            check=False,
        )
        self.assertNotEqual(0, rejected.returncode)
        self.assertIn(
            "Resolved deployment selection does not cover required hosts: db",
            rejected.stderr,
        )

        skipped = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            HOSTS_RAW='app,db'
            NIXBOT_CONFIG_PATH=''
            GROUPS_RAW=''
            REQUIRED_HOSTS_RAW='db'
            NIXBOT_HOSTS_JSON='{"app":{},"db":{"skip":true}}'
            load_all_hosts_json() { printf '["app","db"]'; }
            selected=''
            prepare_run_context selected
            """,
            check=False,
        )
        self.assertNotEqual(0, skipped.returncode)
        self.assertIn(
            "Resolved deployment selection does not cover required hosts: db",
            skipped.stderr,
        )

    def test_repeated_required_hosts_accumulate_in_stable_order(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args \
              --require-hosts app,db \
              --require-hosts 'db parent' \
              --require-hosts=worker,app
            printf '%s\n' "$REQUIRED_HOSTS_RAW"
            validate_required_host_coverage \
              '["app","db","parent","worker"]' \
              '["app","db","parent","worker"]'
            """
        )

        self.assertEqual("app,db,parent,worker\n", result.stdout)

    def test_default_hosts_config_rejects_invalid_values(self):
        result = self.run_script(
            """
            init_vars
            apply_config_defaults '{"config":{"defaultHosts":[]}}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn(
            "Nixbot defaultHosts must be a non-empty string",
            result.stderr,
        )

    def test_capability_config_selects_controller_builder_and_nix_registry(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "abird-gondor-ci": {"resourceId": "abird-ci"},
              "abird-gondor-data": {"resourceId": "abird-data"}
            }'
            apply_config_defaults '{
              "hosts": {
                "abird-gondor-ci": {"resourceId": "abird-ci"},
                "abird-gondor-data": {"resourceId": "abird-data"}
              },
              "config": {
                "controller": "abird-ci",
                "transferBroker": "abird-data",
                "builders": ["abird-ci"],
                "registries": {
                  "nix": {"host": "abird-ci", "url": "http://cache:5000"},
                  "podman": {"host": "abird-data", "url": "https://registry.example"}
                }
              }
            }'
            printf '%s|%s|%s|%s\n' "$CI_TRIGGER_HOST" "$BUILD_HOST" "$BUILD_CACHE_HOST" "$BUILD_CACHE_URL"
            printf '%s\n' "$NIXBOT_CONTROL_PLANE_HOSTS_JSON"
            """
        )

        self.assertEqual(
            "abird-ci|abird-ci|abird-ci|http://cache:5000",
            result.stdout.splitlines()[0],
        )
        self.assertEqual(
            ["abird-gondor-ci", "abird-gondor-data"],
            json.loads(result.stdout.splitlines()[1]),
        )

    def test_canonical_capability_uses_exact_inventory_endpoint(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_DEFAULT_USER=nixbot
            NIXBOT_DEFAULT_KEY_PATH=/key
            NIXBOT_DEFAULT_KNOWN_HOSTS=/known-hosts
            NIXBOT_DEFAULT_BOOTSTRAP_KEY=/bootstrap-key
            NIXBOT_DEFAULT_BOOTSTRAP_USER=root
            NIXBOT_DEFAULT_BOOTSTRAP_PORT=22
            NIXBOT_DEFAULT_BOOTSTRAP_KEY_PATH=/bootstrap-key
            NIXBOT_DEFAULT_AGE_IDENTITY_KEY=''
            NIXBOT_HOSTS_JSON='{
              "gateway": {"target": "gateway.example"},
              "abird-ci": {
                "resourceId": "abird-platform.abird-ci",
                "target": "10.10.0.80"
              },
              "abird-gondor-ci": {
                "resourceId": "abird-ci",
                "target": "10.10.30.80",
                "proxyJump": "gateway"
              }
            }'
            resolve_deploy_target abird-ci | jq -r '[.target, .proxyJump] | join("|")'
            """
        )

        self.assertEqual("10.10.0.80|", result.stdout.strip())

    def test_health_check_ignored_failed_system_units_follow_inventory_endpoint(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{
              "hosts": {{
                "a1-endpoint": {{
                  "resourceId": "pvl-a1",
                  "healthCheck": {{
                    "ignore": [
                      "systemd-backlight@backlight:nvidia_wmi_ec_backlight.service"
                    ]
                  }}
                }},
                "pvl-l5": {{}}
              }},
              "config": {{}}
            }}'
            init_deploy_settings "$config_json" "" 0
            printf 'a1:'
            health_check_ignored_failed_system_units_for pvl-a1 | paste -sd, -
            printf 'l5:'
            health_check_ignored_failed_system_units_for pvl-l5 | paste -sd, -
            """
        )

        self.assertEqual(
            [
                "a1:systemd-backlight@backlight:nvidia_wmi_ec_backlight.service",
                "l5:",
            ],
            result.stdout.splitlines(),
        )

    def test_explicit_build_host_overrides_capability_default(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            parse_args --build-host local
            apply_config_defaults '{
              "hosts": {"abird-gondor-ci": {"resourceId": "abird-ci"}},
              "config": {
                "controller": "abird-ci",
                "transferBroker": "abird-ci",
                "builders": ["abird-ci"],
                "registries": {"nix": {"host": "abird-ci", "url": "http://cache:5000"}}
              }
            }'
            printf '%s\n' "$BUILD_HOST"
            """
        )

        self.assertEqual("local", result.stdout.strip())

    def test_capability_config_rejects_unknown_or_duplicate_hosts(self):
        result = self.run_script(
            """
            init_vars
            apply_config_defaults '{
              "hosts": {"abird-gondor-ci": {"resourceId": "abird-ci"}},
              "config": {
                "controller": "abird-ci",
                "transferBroker": "missing",
                "builders": ["abird-ci", "abird-ci"],
                "registries": {"nix": {"host": "abird-ci", "url": "http://cache:5000"}}
              }
            }'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("Nixbot capability config requires", result.stderr)

    def test_singular_host_option_accepts_one_exact_host_and_overrides_env(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --host app-1
            printf '%s %s %s\n' "$HOST" "$HOSTS_RAW" "$HOSTS_EXPLICIT"

            NIXBOT_HOSTS='env-app'
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --host=app-2
            printf '%s %s %s\n' "$HOST" "$HOSTS_RAW" "$HOSTS_EXPLICIT"
            """
        )

        self.assertEqual(
            [
                "app-1 app-1 1",
                "app-2 app-2 1",
            ],
            result.stdout.splitlines(),
        )

    def test_singular_host_option_is_mutually_exclusive_with_host_selectors(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --host app --hosts app,db
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("Use either --host or --hosts, not both", result.stderr)

    def test_nix_config_keeps_build_identity_separate_from_connection_host(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args \
              --hosts 'abird-gondor-proxy,-gap3-gondor' \
              --nix-config abird-gondor-proxy-zulip-target
            printf '%s|%s|%s\n' \
              "$NIXBOT_NIX_CONFIG_HOST" \
              "$(host_nix_config_for abird-gondor-proxy)" \
              "$(host_nix_config_for gap3-gondor)"
            """
        )

        self.assertEqual(
            "abird-gondor-proxy|abird-gondor-proxy-zulip-target|gap3-gondor",
            result.stdout.strip(),
        )

    def test_nix_config_rejects_ambiguous_host_selection(self):
        for selectors in ("app,db", "app-*", "all", "-old"):
            with self.subTest(selectors=selectors):
                result = self.run_script(
                    f"""
                    init_vars
                    ACTION=deploy
                    normalize_host_action
                    parse_args --hosts '{selectors}' --nix-config app-target
                    """,
                    check=False,
                )

                self.assertNotEqual(0, result.returncode)
                self.assertIn("--nix-config requires exactly one", result.stderr)

    def test_build_plan_uses_nix_config_but_keeps_host_label(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --host proxy --nix-config proxy-target
            NIXBOT_BUILD_PLAN_ATTR_BASE=nixosConfigurations
            NIXBOT_BUILD_PLAN_ATTR_SUFFIX=config.system.build.toplevel.drvPath
            run_supervised_stdout_capture() {
              local -n output_ref="$1"
              shift 2
              printf '%s\n' "$*" >&2
              output_ref=/nix/store/target.drv
            }
            eval_host_build_plan_drv_path proxy
            """
        )

        self.assertEqual("/nix/store/target.drv", result.stdout.strip())
        self.assertIn(
            ".#nixosConfigurations.proxy-target.config.system.build.toplevel.drvPath",
            result.stderr,
        )

    def test_singular_host_option_rejects_selector_syntax(self):
        for host in ("", "all", "group:prod", "app,db", "app-*", "-app"):
            with self.subTest(host=host):
                result = self.run_script(
                    f"""
                    init_vars
                    ACTION=deploy
                    normalize_host_action
                    parse_args --host='{host}'
                    """,
                    check=False,
                )

                self.assertNotEqual(0, result.returncode)
                self.assertIn("--host", result.stderr)

    def test_group_option_is_repeatable_and_composes_with_host_filter(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --group prod --group 'ops,edge' --host app
            printf '%s|%s\n' "$GROUPS_RAW" "$HOSTS_RAW"
            """,
        )

        self.assertEqual("prod,ops,edge|app\n", result.stdout)

    def test_default_deploy_jobs_preserves_operational_default(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args
            printf '%s %s\n' \
              "$NIXBOT_PARALLEL_JOBS" \
              "$NIXBOT_PARALLEL_JOBS_PER_DOMAIN"
            """,
        )

        self.assertEqual("8 8\n", result.stdout)

    def test_deploy_jobs_per_domain_config_and_cli_precedence(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --deploy-jobs 6
            apply_config_defaults '{"config":{"deployJobsPerDomain":2}}'
            printf 'config:%s\n' "$NIXBOT_PARALLEL_JOBS_PER_DOMAIN"

            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --deploy-jobs 6 --deploy-jobs-per-domain 3
            apply_config_defaults '{"config":{"deployJobsPerDomain":2}}'
            printf 'cli:%s\n' "$NIXBOT_PARALLEL_JOBS_PER_DOMAIN"
            """
        )

        self.assertEqual(["config:2", "cli:3"], result.stdout.splitlines())

    def test_deploy_jobs_per_domain_rejects_invalid_config(self):
        result = self.run_script(
            """
            init_vars
            apply_config_defaults '{"config":{"deployJobsPerDomain":0}}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn(
            "Nixbot deployJobsPerDomain must be a positive integer",
            result.stderr,
        )

    def test_clean_argument_parsing_accepts_action_and_option_forms(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --clean=all
            printf '%s %s %s\n' "$ACTION" "$HOST_ACTION" "$NIXBOT_CLEAN_MODE"

            init_vars
            ACTION=clean
            normalize_host_action
            parse_args --clean
            printf '%s %s %s\n' "$ACTION" "$HOST_ACTION" "$NIXBOT_CLEAN_MODE"
            """
        )

        self.assertEqual(
            [
                "clean clean all",
                "clean clean auto",
            ],
            result.stdout.splitlines(),
        )

    def test_clean_auto_removes_old_run_and_diag_dirs_only(self):
        result = self.run_script(
            """
            init_vars
            RUNTIME_WORK_ROOT="$TEST_WORK_DIR/shm-nixbot"
            NIXBOT_DIAG_KEEP_ROOT="$TEST_WORK_DIR/var-nixbot"
            mkdir -p \
              "$RUNTIME_WORK_ROOT/run-old" \
              "$RUNTIME_WORK_ROOT/diag-old" \
              "$RUNTIME_WORK_ROOT/run-new" \
              "$RUNTIME_WORK_ROOT/other-old" \
              "$NIXBOT_DIAG_KEEP_ROOT/diag-old" \
              "$NIXBOT_DIAG_KEEP_ROOT/diag-new"
            touch -d '2 days ago' \
              "$RUNTIME_WORK_ROOT/run-old" \
              "$RUNTIME_WORK_ROOT/diag-old" \
              "$RUNTIME_WORK_ROOT/other-old" \
              "$NIXBOT_DIAG_KEEP_ROOT/diag-old"
            NIXBOT_CLEAN_MODE=auto
            run_clean_action >/dev/null
            for path in \
              "$RUNTIME_WORK_ROOT/run-old" \
              "$RUNTIME_WORK_ROOT/diag-old" \
              "$NIXBOT_DIAG_KEEP_ROOT/diag-old"; do
              [ ! -e "$path" ] || printf 'kept-old %s\n' "$path"
            done
            for path in \
              "$RUNTIME_WORK_ROOT/run-new" \
              "$RUNTIME_WORK_ROOT/other-old" \
              "$NIXBOT_DIAG_KEEP_ROOT/diag-new"; do
              [ -e "$path" ] || printf 'removed-kept %s\n' "$path"
            done
            """,
            env={"TEST_WORK_DIR": str(self.work_dir)},
        )

        self.assertEqual("", result.stdout.strip())

    def test_clean_all_removes_runtime_and_diag_roots(self):
        result = self.run_script(
            """
            init_vars
            RUNTIME_WORK_ROOT="$TEST_WORK_DIR/shm-nixbot"
            NIXBOT_DIAG_KEEP_ROOT="$TEST_WORK_DIR/var-nixbot"
            mkdir -p "$RUNTIME_WORK_ROOT/run-new" "$NIXBOT_DIAG_KEEP_ROOT/diag-new"
            NIXBOT_CLEAN_MODE=all
            run_clean_action >/dev/null
            [ ! -e "$RUNTIME_WORK_ROOT" ] || printf 'kept-runtime\n'
            [ ! -e "$NIXBOT_DIAG_KEEP_ROOT" ] || printf 'kept-diag\n'
            """,
            env={"TEST_WORK_DIR": str(self.work_dir)},
        )

        self.assertEqual("", result.stdout.strip())

    def test_clean_ci_trigger_forwards_hostless_clean_request(self):
        result = self.run_script(
            """
            init_vars
            ACTION=clean
            normalize_host_action
            CI_TRIGGER=1
            NIXBOT_CLEAN_MODE=all
            SHA=""
            load_deploy_config_bundle() { printf '{"config":{},"override":{},"overrideActive":0}'; }
            init_deploy_settings() { :; }
            apply_config_defaults() {
              CI_TRIGGER_USER=ci
              CI_TRIGGER_HOST=ci-host
            }
            resolve_ci_trigger_connection() { :; }
            configure_ci_trigger_ssh_opts() { CI_TRIGGER_SSH_OPTS=(); }
            encode_ssh_command_args() { printf '%s\n' "$*"; }
            ssh() {
              printf '%s\n' "$*"
            }
            run_ci_trigger
            """
        )

        self.assertIn("ci@ci-host", result.stdout)
        self.assertIn("clean --no-override --clean all", result.stdout)
        self.assertNotIn("--hosts", result.stdout)
        self.assertNotIn("--sha", result.stdout)

    def test_ci_trigger_preserves_group_scope_and_host_filter(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            GROUPS_RAW='prod'
            HOSTS_RAW='app,-old'
            HOSTS_EXPLICIT=1
            SHA=abcdef0
            CI_TRIGGER_USER=ci
            CI_TRIGGER_HOST=ci-host
            load_deploy_config_bundle() { printf '{"config":{},"override":{},"overrideActive":0}'; }
            init_deploy_settings() { :; }
            resolve_ci_trigger_connection() { :; }
            configure_ci_trigger_ssh_opts() { CI_TRIGGER_SSH_OPTS=(); }
            encode_ssh_command_args() { printf '%s\n' "$*"; }
            ssh() {
              printf '%s\n' "$*"
            }
            run_ci_trigger
            """
        )

        self.assertIn("ci@ci-host", result.stdout)
        self.assertIn("--group prod", result.stdout)
        self.assertIn("--hosts app,-old", result.stdout)

    def test_ci_trigger_preserves_required_host_coverage(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            HOSTS_RAW='app,-old'
            HOSTS_EXPLICIT=1
            REQUIRED_HOSTS_RAW='app,db'
            SHA=abcdef0
            CI_TRIGGER_USER=ci
            CI_TRIGGER_HOST=ci-host
            load_deploy_config_bundle() { printf '{"config":{},"override":{},"overrideActive":0}'; }
            init_deploy_settings() { :; }
            resolve_ci_trigger_connection() { :; }
            configure_ci_trigger_ssh_opts() { CI_TRIGGER_SSH_OPTS=(); }
            encode_ssh_command_args() { printf '%s\\n' "$*"; }
            ssh() { printf '%s\\n' "$*"; }
            run_ci_trigger
            """
        )
        self.assertIn("--hosts app,-old", result.stdout)
        self.assertIn("--require-hosts app,db", result.stdout)

    def test_ci_trigger_does_not_flatten_group_only_selection(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --group prod --restart-managed
            SHA=abcdef0
            CI_TRIGGER_USER=ci
            CI_TRIGGER_HOST=ci-host
            load_deploy_config_bundle() { printf '{"config":{},"override":{},"overrideActive":0}'; }
            init_deploy_settings() { :; }
            resolve_ci_trigger_connection() { :; }
            configure_ci_trigger_ssh_opts() { CI_TRIGGER_SSH_OPTS=(); }
            encode_ssh_command_args() { printf '%s\n' "$*"; }
            ssh() {
              printf '%s\n' "$*"
            }
            run_ci_trigger
            """
        )

        self.assertIn("--group prod", result.stdout)
        self.assertIn("--restart-managed", result.stdout)
        self.assertNotIn("--hosts", result.stdout)

    def test_ci_trigger_preserves_singular_host_selection(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args --host app
            SHA=abcdef0
            CI_TRIGGER_USER=ci
            CI_TRIGGER_HOST=ci-host
            load_deploy_config_bundle() { printf '{"config":{},"override":{},"overrideActive":0}'; }
            init_deploy_settings() { :; }
            resolve_ci_trigger_connection() { :; }
            configure_ci_trigger_ssh_opts() { CI_TRIGGER_SSH_OPTS=(); }
            encode_ssh_command_args() { printf '%s\n' "$*"; }
            ssh() {
              printf '%s\n' "$*"
            }
            run_ci_trigger
            """
        )

        self.assertIn("--host app", result.stdout)
        self.assertNotIn("--hosts", result.stdout)

    def test_clear_remote_locks_is_no_longer_a_nixbot_action(self):
        result = self.run_script(
            """
            init_vars
            ACTION=clear-remote-locks
            parse_args --hosts app
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("Unsupported action: clear-remote-locks", result.stderr)

    def test_pre_activation_podman_image_pull_command_uses_built_system_plan(self):
        result = self.run_script(
            """
            init_vars
            command="$(build_pre_activation_podman_image_pulls_cmd /nix/store/new-system)"
            bash -n <<<"$command"
            printf '%s' "$command"
            """
        )

        command = result.stdout
        self.assertIn("_remote_pre_activation_podman_image_pulls /nix/store/new-system", command)
        self.assertIn('${system_path}/share/podman-compose/image-pulls.json', command)
        self.assertIn('${system_path}/sw/bin/podman-compose-image-pull-all', command)
        self.assertIn('ABIRD_ACQUIRE_PROGRESS=1', command)
        self.assertIn("NIX_PODMAN_COMPOSE_IMAGE_PULL_PLAN", command)
        self.assertIn("[prefetch-podman-image] start", command)

    def test_pre_activation_ai_model_command_uses_built_system_runner(self):
        result = self.run_script(
            """
            init_vars
            command="$(build_pre_activation_ai_model_prefetch_cmd /nix/store/new-system)"
            bash -n <<<"$command"
            printf '%s' "$command"
            """
        )

        command = result.stdout
        self.assertIn("_remote_pre_activation_ai_model_prefetch /nix/store/new-system", command)
        self.assertIn('${system_path}/sw/bin/ai-model-prefetch-all', command)
        self.assertIn('ABIRD_ACQUIRE_PROGRESS=1', command)
        self.assertNotIn("AI_MODEL_PREFETCH_PLAN", command)
        self.assertNotIn("caching declared AI models with", command)

    def test_dry_run_skips_pre_activation_downloads(self):
        result = self.run_script(
            """
            init_vars
            DRY_RUN=1
            run_prepared_root_command_with_retry() {
              printf 'unexpected remote acquisition\n'
              return 99
            }
            run_pre_activation_podman_image_pulls app /nix/store/new-system
            run_pre_activation_ai_model_prefetch app /nix/store/new-system
            """
        )

        self.assertEqual("", result.stdout)
        self.assertIn(
            "[prefetch-podman-image] skipped node=app reason=dry-run",
            result.stderr,
        )
        self.assertIn(
            "[prefetch-ai-model] skipped node=app reason=dry-run",
            result.stderr,
        )

    def test_candidate_lease_commands_are_candidate_bound_and_valid_bash(self):
        result = self.run_script(
            """
            init_vars
            RUNTIME_WORK_DIR=/dev/shm/nixbot/run-test
            acquire="$(build_candidate_lease_cmd acquire app /nix/store/new-system)"
            release="$(build_candidate_lease_cmd release app /nix/store/new-system)"
            bash -n <<<"$acquire"
            bash -n <<<"$release"
            grep -F '/run/nixbot/acquired-candidates' <<<"$acquire"
            grep -F 'acquired candidate is unavailable' <<<"$acquire"
            grep -F 'candidate lease no longer names the acquired generation' <<<"$release"
            """
        )

        self.assertEqual(3, len(result.stdout.splitlines()))

    def test_automation_wrappers_are_non_login_so_nounset_cannot_break_logout(self):
        result = self.run_script(
            """
            init_vars
            REMOTE_SYSTEM_BASH=/run/current-system/sw/bin/bash
            root_command="$(build_wrapped_root_command 'set -Eeuo pipefail; true' root 0)"
            BUILD_HOST=builder
            prepare_role_host_ssh_context() {
              printf -v "$2" '%s' root@builder
              local -n opts_ref="$3"
              opts_ref=()
              printf -v "$4" '%s' ''
            }
            ssh() { printf '%s\n' "${*: -1}"; }
            build_command="$(run_build_host_command_once 'set -Eeuo pipefail; true')"
            printf '%s\n%s\n' "$root_command" "$build_command"
            """
        )

        commands = result.stdout.splitlines()
        self.assertEqual(2, len(commands))
        for command in commands:
            self.assertIn("/run/current-system/sw/bin/bash -c ", command)
            self.assertNotIn(" -lc ", command)

    def test_acquire_and_snapshot_labels_are_human_readable(self):
        result = self.run_script(
            """
            init_vars
            FORCE_PREFIX_HOST_LOGS=0
            log_group_host_stage_title acquire app
            log_host_phase_duration app acquire 2
            log_host_phase_duration app snapshot 3
            """
        )

        self.assertEqual("Phase: Acquire / app", result.stdout.strip())
        self.assertIn("Acquire duration: 2s", result.stderr)
        self.assertIn("Snapshot duration: 3s", result.stderr)

    def test_host_acquisition_completes_before_activation(self):
        result = self.run_script(
            """
            init_vars
            candidate_file="${TMPDIR:-/tmp}/nixbot-test-candidate.$$"
            trap 'rm -f "$candidate_file"' EXIT
            DRY_RUN=1
            BUILD_HOST=local
            NIXBOT_IF_CHANGED=0
            GOAL=switch
            PREP_DEPLOY_AGE_IDENTITY_KEY=
            log_host_stage() { :; }
            host_parent_for() { return 1; }
            run_parented_host_operation_with_retry() {
              shift 2
              "$@"
            }
            prepare_host_transport_for_deploy() {
              PREP_DEPLOY_LOCAL_EXEC=1
              PREP_USING_BOOTSTRAP_FALLBACK=0
              PREP_DEPLOY_SSH_TARGET=
              PREP_DEPLOY_SSH_OPTS=()
              return 0
            }
            run_pre_switch_preparation() { printf 'prepare\\n'; }
            run_candidate_generation_admission() { printf 'admit-generation:%s\\n' "$1"; }
            copy_system_path_from_local_to_prepared_target() { printf 'copy:%s:%s\\n' "$1" "$2"; }
            run_pre_activation_podman_image_pulls() { printf 'prepull:%s:%s\\n' "$1" "$2"; }
            run_pre_activation_ai_model_prefetch() { printf 'prefetch:%s:%s\\n' "$1" "$2"; }
            set_candidate_lease() { printf 'lease:%s:%s:%s\\n' "$1" "$2" "$3"; }
            activate_prepared_system_path() { printf 'activate:%s:%s\\n' "$1" "$2"; }
            acquire_host app /nix/store/new-system '' "$candidate_file"
            activate_acquired_host app /nix/store/new-system
            """
        )

        self.assertEqual(
            [
                "copy:app:/nix/store/new-system",
                "lease:acquire:app:/nix/store/new-system",
                "admit-generation:/nix/store/new-system",
                "prepull:app:/nix/store/new-system",
                "prefetch:app:/nix/store/new-system",
                "lease:acquire:app:/nix/store/new-system",
                "prepare",
                "activate:app:/nix/store/new-system",
            ],
            result.stdout.splitlines(),
        )

    def test_remote_build_acquisition_and_activation_use_the_same_barrier(self):
        result = self.run_script(
            """
            init_vars
            candidate_file="${TMPDIR:-/tmp}/nixbot-test-candidate.$$"
            trap 'rm -f "$candidate_file"' EXIT
            PREP_DEPLOY_AGE_IDENTITY_KEY=
            run_parented_host_operation_with_retry() {
              shift 2
              "$@"
            }
            prepare_host_transport_for_deploy() {
              PREP_DEPLOY_LOCAL_EXEC=1
              PREP_USING_BOOTSTRAP_FALLBACK=0
              PREP_DEPLOY_SSH_TARGET=
              PREP_DEPLOY_SSH_OPTS=()
              return 0
            }
            register_active_deploy() { :; }
            unregister_active_deploy() { :; }
            prepare_remote_build_system_path_on_prepared_target() {
              printf 'distribute:%s:%s\\n' "$1" "$2"
            }
            run_pre_switch_preparation() { printf 'prepare\\n'; }
            run_candidate_generation_admission() { printf 'admit-generation:%s\\n' "$1"; }
            run_pre_activation_podman_image_pulls() { printf 'prepull:%s:%s\\n' "$1" "$2"; }
            run_pre_activation_ai_model_prefetch() { printf 'prefetch:%s:%s\\n' "$1" "$2"; }
            set_candidate_lease() { printf 'lease:%s:%s:%s\\n' "$1" "$2" "$3"; }
            mark_deploy_activation_started() { printf 'mark:%s\\n' "$1"; }
            activate_prepared_system_path() { printf 'activate:%s:%s\\n' "$1" "$2"; }
            acquire_remote_build_host_path app /nix/store/new-system "$candidate_file"
            activate_acquired_host app /nix/store/new-system
            """
        )

        self.assertEqual(
            [
                "distribute:app:/nix/store/new-system",
                "lease:acquire:app:/nix/store/new-system",
                "admit-generation:/nix/store/new-system",
                "prepull:app:/nix/store/new-system",
                "prefetch:app:/nix/store/new-system",
                "lease:acquire:app:/nix/store/new-system",
                "prepare",
                "mark:app",
                "activate:app:/nix/store/new-system",
                "lease:release:app:/nix/store/new-system",
            ],
            result.stdout.splitlines(),
        )

    def test_candidate_lease_intent_survives_ambiguous_acquire_failure(self):
        result = self.run_script(
            """
            init_vars
            candidate_file="${TMPDIR:-/tmp}/nixbot-test-candidate.$$"
            trap 'rm -f "$candidate_file"' EXIT
            PREP_DEPLOY_AGE_IDENTITY_KEY=
            run_parented_host_operation_with_retry() {
              shift 2
              "$@"
            }
            prepare_host_transport_for_deploy() { return 0; }
            prepare_remote_build_system_path_on_prepared_target() { return 0; }
            set_candidate_lease() { return 23; }
            set +e
            acquire_remote_build_host_path app /nix/store/new-system "$candidate_file"
            printf 'rc:%s\n' "$?"
            set -e
            cat "$candidate_file"
            """
        )

        self.assertEqual(
            ["rc:23", "/nix/store/new-system"], result.stdout.splitlines()
        )

    def test_generation_admission_failure_stops_candidate_acquisition(self):
        result = self.run_script(
            """
            init_vars
            candidate_file="${TMPDIR:-/tmp}/nixbot-test-candidate.$$"
            trap 'rm -f "$candidate_file"' EXIT
            DRY_RUN=0
            BUILD_HOST=local
            NIXBOT_IF_CHANGED=0
            GOAL=switch
            PREP_DEPLOY_AGE_IDENTITY_KEY=
            log_host_stage() { :; }
            host_parent_for() { return 1; }
            run_parented_host_operation_with_retry() {
              shift 2
              "$@"
            }
            prepare_host_transport_for_deploy() {
              PREP_DEPLOY_LOCAL_EXEC=1
              PREP_USING_BOOTSTRAP_FALLBACK=0
              PREP_DEPLOY_SSH_TARGET=
              PREP_DEPLOY_SSH_OPTS=()
              return 0
            }
            register_active_deploy() { :; }
            unregister_active_deploy() { :; }
            copy_system_path_from_local_to_prepared_target() { printf 'copy\\n'; }
            set_candidate_lease() { printf 'lease:%s\\n' "$1"; }
            run_candidate_generation_admission() {
              printf 'admit-generation\\n'
              return 23
            }
            run_pre_activation_podman_image_pulls() { printf 'unexpected-image-pull\\n'; }
            run_pre_activation_ai_model_prefetch() { printf 'unexpected-model-prefetch\\n'; }
            mark_deploy_activation_started() { printf 'unexpected-mark\\n'; }
            activate_prepared_system_path() { printf 'unexpected-activate\\n'; }
            if acquire_host app /nix/store/new-system '' "$candidate_file"; then
              printf 'unexpected-success\\n'
            else
              printf 'rc:%s\\n' "$?"
            fi
            """
        )

        self.assertEqual(
            ["copy", "lease:acquire", "admit-generation", "lease:release", "rc:23"],
            result.stdout.splitlines(),
        )
        self.assertNotIn("unexpected-", result.stdout)

    def test_remote_build_dry_run_skips_distribution_and_markers(self):
        result = self.run_script(
            """
            init_vars
            candidate_file="${TMPDIR:-/tmp}/nixbot-test-candidate.$$"
            trap 'rm -f "$candidate_file"' EXIT
            DRY_RUN=1
            PREP_DEPLOY_AGE_IDENTITY_KEY=
            run_parented_host_operation_with_retry() {
              shift 2
              "$@"
            }
            prepare_host_transport_for_deploy() {
              PREP_DEPLOY_LOCAL_EXEC=1
              PREP_USING_BOOTSTRAP_FALLBACK=0
              PREP_DEPLOY_SSH_TARGET=
              PREP_DEPLOY_SSH_OPTS=()
              return 0
            }
            register_active_deploy() { printf 'unexpected-register\n'; }
            unregister_active_deploy() { printf 'unexpected-unregister\n'; }
            ensure_remote_build_output_available() { printf 'unexpected-realize\n'; }
            copy_system_path_from_build_cache_to_prepared_target() { printf 'unexpected-cache-copy\n'; }
            copy_system_path_from_build_cache_via_local_to_prepared_target() { printf 'unexpected-relay\n'; }
            mark_deploy_activation_started() { printf 'unexpected-mark\n'; }
            run_candidate_generation_admission() { return 0; }
            activate_prepared_system_path() { printf 'activate:%s:%s\n' "$1" "$2"; }
            acquire_remote_build_host_path app /nix/store/new-system "$candidate_file"
            activate_acquired_host app /nix/store/new-system
            """
        )

        self.assertEqual(
            ["activate:app:/nix/store/new-system"],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "DRY-RUN: skipping remote-build closure distribution to app: /nix/store/new-system",
            result.stderr,
        )
        self.assertIn(
            "[prefetch-podman-image] skipped node=app reason=dry-run",
            result.stderr,
        )
        self.assertIn(
            "[prefetch-ai-model] skipped node=app reason=dry-run",
            result.stderr,
        )
        self.assertNotIn("unexpected-", result.stdout)

    def test_health_starting_timeout_uses_native_podman_compose_registry(self):
        registry = self.work_dir / "control-registry.json"
        registry.write_text(
            json.dumps(
                {
                    "demo-app": {"timeoutReadySeconds": 45},
                    "demo-db": {"timeoutReadySeconds": 120},
                    "demo-worker": {"timeoutReadySeconds": 30},
                }
            ),
            encoding="utf-8",
        )
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_PODMAN_COMPOSE_CONTROL_REGISTRY={registry}
            _remote_health_check_starting_timeout_seconds
            """
        )

        self.assertEqual("180\n", result.stdout)

    def test_health_uses_timeout_from_observed_transitional_user_unit(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\n'; }
            _remote_health_check_held_user_units() { :; }
            _remote_health_check_expected_user_units() { :; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user list-units --state=activating,deactivating,reloading"*)
                  printf 'abird-ollama-models-pull.service loaded activating start start Reconcile declarative Ollama models\n'
                  ;;
                *"systemctl --user show --property=Environment --value abird-ollama-models-pull.service"*)
                  printf 'NIXBOT_TIMEOUT_READY_SECONDS=3600\n'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            NIXBOT_PODMAN_COMPOSE_CONTROL_REGISTRY=/nonexistent/nixbot-control-registry.json
            budget="$(_remote_health_check_starting_timeout_seconds)"
            printf 'rc:%s timeout:%s count:%s budget:%s\n' \
              "$rc" \
              "$NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS" \
              "$NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT" \
              "$budget"
            """
        )

        self.assertEqual("rc:2 timeout:3600 count:1 budget:3600\n", result.stdout)
        self.assertIn("abird-ollama-models-pull.service", result.stderr)

    def test_host_selector_parsing_supports_globs_exclusions_and_implicit_all(self):
        result = self.run_script(
            """
            init_vars
            all='["abird-corp","abird-data","gap3-web","gap3-db"]'
            parse_host_selectors_json "$all" 'abird-*,-abird-data,missing*' 0
            parse_host_selectors_json "$all" '-gap3-db' 1
            """
        )

        explicit, implicit = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(
            {
                "selected": ["abird-corp", "abird-data", "missing*"],
                "excluded": ["abird-data"],
            },
            explicit,
        )
        self.assertEqual(
            {
                "selected": ["abird-corp", "abird-data", "gap3-web", "gap3-db"],
                "excluded": ["gap3-db"],
            },
            implicit,
        )

    def test_group_scope_is_filtered_by_host_selectors(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{"app":{},"db":{},"shared":{},"other":{}}'
            NIXBOT_GROUPS_JSON='{"prod":["app","db","shared"]}'
            NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON='{"prod":[]}'
            GROUPS_RAW=prod
            HOSTS_RAW='all,-db'
            resolve_selected_hosts_json '["app","db","shared","other"]'
            """
        )

        self.assertEqual(["app", "shared"], json.loads(result.stdout))

    def test_group_scope_rejects_unknown_group_and_host_outside_group(self):
        unknown = self.run_script(
            """
            init_vars
            NIXBOT_GROUPS_JSON='{"prod":["app"]}'
            GROUPS_RAW=missing
            parse_group_selectors_json
            """,
            check=False,
        )
        self.assertNotEqual(0, unknown.returncode)
        self.assertIn("Unknown group requested: missing", unknown.stderr)

        outside = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{"app":{},"other":{}}'
            NIXBOT_GROUPS_JSON='{"prod":["app"]}'
            NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON='{"prod":[]}'
            GROUPS_RAW=prod
            HOSTS_RAW=other
            resolve_selected_hosts_json '["app","other"]'
            """,
            check=False,
        )
        self.assertNotEqual(0, outside.returncode)
        self.assertIn("Unknown hosts requested: other", outside.stderr)

    def test_group_selection_rejects_members_missing_from_host_inventory(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{"app":{},"ghost":{}}'
            NIXBOT_GROUPS_JSON='{"prod":["app","ghost"]}'
            NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON='{"prod":[]}'
            GROUPS_RAW=prod
            HOSTS_RAW=all
            resolve_selected_hosts_json '["app"]'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("Unknown hosts requested: ghost", result.stderr)

    def test_bash_completion_separates_group_and_host_values(self):
        completion = self.repo_root / "pkgs/tools/nixbot/nixbot.bash"
        result = self.run_script(
            f"""
            source <(sed '$d' {completion})
            _nixbot_hosts() {{ printf '%s\\n' app db; }}
            _nixbot_groups() {{ printf '%s\\n' prod stage; }}
            _nixbot_compgen_words() {{
              local stem="$1" words="$2" candidate
              COMPREPLY=()
              for candidate in $words; do
                [[ "$candidate" == "$stem"* ]] || continue
                COMPREPLY+=("$candidate")
              done
            }}

            COMPREPLY=()
            _nixbot_complete_group_value 'pr'
            printf 'group:%s\\n' "${{COMPREPLY[*]}}"

            COMPREPLY=()
            _nixbot_complete_hosts_value '-d'
            printf 'negative:%s\\n' "${{COMPREPLY[*]}}"

            COMPREPLY=()
            _nixbot_complete_host_value 'a'
            printf 'single:%s\\n' "${{COMPREPLY[*]}}"
            """
        )

        self.assertIn("group:prod", result.stdout)
        self.assertIn("negative:-db", result.stdout)
        self.assertIn("single:app", result.stdout)
        self.assertNotIn("single:all", result.stdout)

    def test_group_selection_dependency_expansion_respects_exclusions(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "ci": {},
              "parent": {},
              "app": {"parent":"parent","deps":["db"],"target":"10.0.0.10"},
              "db": {"after":["ci"]},
              "skipped": {"skip": true}
            }'
            NIXBOT_GROUPS_JSON='{"prod":["app","skipped"]}'
            NIXBOT_GROUP_DEPENDENCY_EXCLUSIONS_JSON='{"prod":["db"]}'
            GROUPS_RAW=prod
            HOSTS_RAW=all
            resolve_selected_hosts_json '["ci","parent","app","db","skipped"]'
            """
        )

        self.assertEqual(["parent", "app", "skipped"], json.loads(result.stdout))

    def test_execution_policy_rejects_dependencies_on_skipped_or_optional_hosts(self):
        skipped = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{"app":{"deps":["dep"]},"dep":{"skip":true}}'
            validate_selected_host_execution_policies '["app","dep"]'
            """,
            check=False,
        )
        self.assertNotEqual(0, skipped.returncode)
        self.assertIn("cannot depend on skipped host dep", skipped.stderr)

        optional = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{"app":{"deps":["dep"]},"dep":{"deploy":"optional"}}'
            validate_selected_host_execution_policies '["app","dep"]'
            """,
            check=False,
        )
        self.assertNotEqual(0, optional.returncode)
        self.assertIn("cannot depend on non-strict deploy host dep", optional.stderr)

    def test_parent_resource_and_command_templates_have_generic_fallbacks(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE="$NIXBOT_DEFAULT_PARENT_RECONCILE_TEMPLATE_FALLBACK"
            NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE="$NIXBOT_DEFAULT_PARENT_SETTLE_TEMPLATE_FALLBACK"
            NIXBOT_HOSTS_JSON='{"guest":{"parent":"parent","resourceId":"tenant/guest"},"plain":{}}'
            host_parent_resource_for guest
            host_parent_resource_for plain
            host_parent_reconcile_template_for guest
            host_parent_settle_template_for guest
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("tenant/guest", lines[0])
        self.assertEqual("plain", lines[1])
        self.assertIn("incus-machines-reconciler", lines[2])
        self.assertIn("incus-machines-settlement", lines[3])
        self.assertNotIn("gap3", "\n".join(lines[2:]))

    def test_group_derivation_splits_positive_groups_and_dependency_exclusions(self):
        result = self.run_script(
            """
            config='{
              "hosts": {
                "app": {"groups":["prod","web","-shared"]},
                "db": {"groups":["prod","db"]},
                "ops": {"groups":["ops","prod","-shared"]},
                "ungrouped": {}
              }
            }'
            derive_groups_json "$config"
            derive_group_dependency_exclusions_json "$config"
            """
        )

        groups, exclusions = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(
            {
                "db": ["db"],
                "ops": ["ops"],
                "prod": ["app", "db", "ops"],
                "web": ["app"],
            },
            groups,
        )
        self.assertEqual({"shared": ["app", "ops"]}, exclusions)

    def test_group_derivation_rejects_invalid_group_shapes(self):
        result = self.run_script(
            """
            derive_groups_json '{"hosts":{"bad":{"groups":"prod"}}}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("host groups must be lists", result.stderr)

    def test_selection_helpers_filter_skipped_hosts_and_render_annotations(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "parent": {},
              "app": {
                "parent": "parent",
                "target": "10.0.0.10",
                "deploy": "optional",
                "wait": 7
              },
              "db": {"target": "10.0.0.11", "proxyJump": "parent"},
              "tunnel": {"target": "tunnel.example", "proxyCommand": "tunnel --credential DO-NOT-DISPLAY"},
              "skipped": {"skip": true}
            }'
            filter_runnable_hosts_json '["parent","app","skipped","db"]'
            bash_args_to_json_array "${FULLY_SKIPPED_HOSTS[@]}"
            emit_annotated_selected_hosts '["parent","app","skipped","db","tunnel"]'
            print_selected_hosts_block '["parent","app","skipped","db","tunnel"]'
            """,
        )

        lines = result.stdout.splitlines()
        self.assertEqual(["parent", "app", "db"], json.loads(lines[0]))
        self.assertEqual(["skipped"], json.loads(lines[1]))
        self.assertEqual(
            [
                "parent (target: parent)",
                "app (target: 10.0.0.10, deploy: optional, wait: 7s, parent: parent)",
                "db (target: 10.0.0.11) via parent",
                "tunnel (target: tunnel.example) via proxy-command",
            ],
            lines[2:],
        )
        self.assertEqual(
            "Hosts:\n" + "".join(f"  - {line}\n" for line in lines[2:]),
            result.stderr,
        )
        self.assertNotIn("DO-NOT-DISPLAY", result.stdout + result.stderr)

    def test_control_plane_unit_is_last_by_default_and_first_when_requested(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "controller": {},
              "registry": {},
              "parent": {},
              "db": {},
              "app": {"parent":"parent","deps":["db"]},
              "worker": {"after":["app"]}
            }'
            NIXBOT_CONTROL_PLANE_HOSTS_JSON='["controller","registry"]'
            selected='["controller","registry","parent","db","app","worker"]'
            ordered="$(order_selected_hosts_json "$selected" "$selected")"
            printf '%s\n' "$ordered"
            selected_host_levels_json "$ordered" | jq -c .
            CONTROL_PLANE_FIRST=1
            ordered="$(order_selected_hosts_json "$selected" "$selected")"
            printf '%s\n' "$ordered"
            selected_host_levels_json "$ordered" | jq -c .
            """
        )

        default_order, default_levels, first_order, first_levels = [
            json.loads(line) for line in result.stdout.splitlines()
        ]
        self.assertEqual(
            ["parent", "db", "app", "worker", "controller", "registry"],
            default_order,
        )
        self.assertEqual(
            [["parent", "db"], ["app"], ["worker"], ["controller"], ["registry"]],
            default_levels,
        )
        self.assertEqual(
            ["controller", "registry", "parent", "db", "app", "worker"],
            first_order,
        )
        self.assertEqual(
            [["controller"], ["registry"], ["parent", "db"], ["app"], ["worker"]],
            first_levels,
        )

    def test_control_plane_first_preserves_controller_dependencies(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "controller": {"deps":["proxy"]},
              "registry": {},
              "id": {},
              "proxy": {"after":["id"]},
              "app": {}
            }'
            CONTROL_PLANE_FIRST=1
            NIXBOT_CONTROL_PLANE_HOSTS_JSON='["controller","registry"]'
            selected='["controller","registry","id","proxy","app"]'
            ordered="$(order_selected_hosts_json "$selected" "$selected")"
            printf '%s\n' "$ordered"
            selected_host_levels_json "$ordered" | jq -c .
            """
        )

        ordered, levels = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertLess(ordered.index("proxy"), ordered.index("controller"))
        self.assertLess(ordered.index("controller"), ordered.index("registry"))
        self.assertEqual(
            [["id", "app"], ["proxy"], ["controller"], ["registry"]],
            levels,
        )

    def test_default_control_plane_unit_stays_together_before_its_consumers(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "controller": {},
              "registry": {},
              "consumer": {"deps":["controller"]}
            }'
            NIXBOT_CONTROL_PLANE_HOSTS_JSON='["controller","registry"]'
            selected='["controller","registry","consumer"]'
            order_selected_hosts_json "$selected" "$selected"
            """
        )

        self.assertEqual(
            ["controller", "registry", "consumer"],
            json.loads(result.stdout),
        )

    def test_deploy_dependencies_merge_into_inventory_edges(self):
        result = self.run_script(
            """
            config='{
              "hosts": {
                "ci": {"deps":["id"]},
                "id": {},
                "proxy": {},
                "zulip": {}
              },
              "config": {}
            }'
            dependencies='{"ci":["proxy","zulip","proxy"]}'
            merge_deploy_dependencies_json "$config" "$dependencies" | jq -c .hosts.ci.deps
            """
        )

        self.assertEqual(["id", "proxy", "zulip"], json.loads(result.stdout))

    def test_deploy_dependencies_use_default_and_override_keys(self):
        result = self.run_script(
            """
            init_vars
            git() {
              printf '%s\n' "$PWD"
            }
            run_supervised_stdout_capture() {
              local output_name="$1"
              shift 2
              printf -v "$output_name" '%s' '{"ci":["runtime"]}'
              printf 'installable:%s\n' "${!#}" >&2
            }
            config='{
              "hosts":{"ci":{},"runtime":{}},
              "config":{}
            }'
            apply_configured_deploy_dependencies_json \
              "$config" hosts/nixbot.nix | jq -c .hosts.ci.deps
            config='{
              "hosts":{"ci":{},"runtime":{}},
              "config":{"deployDepsKey":"custom.deployDeps"}
            }'
            apply_configured_deploy_dependencies_json \
              "$config" hosts/nixbot.nix | jq -c .hosts.ci.deps
            """
        )

        self.assertEqual(
            [["runtime"], ["runtime"]],
            [json.loads(line) for line in result.stdout.splitlines()],
        )
        self.assertIn("#nixbot.deployDependencies", result.stderr)
        self.assertIn("#custom.deployDeps", result.stderr)

    def test_deploy_config_accepts_data_or_stack_aware_function(self):
        repository = self.work_dir / "inventory-repository"
        trace = self.work_dir / "nix-arguments"
        config_dir = repository / "config"
        hosts_dir = repository / "hosts"
        config_dir.mkdir(parents=True)
        hosts_dir.mkdir()
        (config_dir / "default.nix").write_text(
            '{ stacks.demo.target = "from-stack"; }\n',
            encoding="utf-8",
        )
        functional = hosts_dir / "functional.nix"
        functional.write_text(
            "{ stacks, ... }: { hosts.app.target = stacks.demo.target; config = {}; }\n",
            encoding="utf-8",
        )
        data = hosts_dir / "data.nix"
        data.write_text(
            '{ hosts.app.target = "plain-data"; config = {}; }\n',
            encoding="utf-8",
        )

        result = self.run_script(
            f"""
            init_vars
            git() {{ printf '%s\n' {repository}; }}
            nix() {{
              printf '%s\n' "$@" >> {trace}
              case "$*" in
                *functional.nix*) printf '%s\n' '{{"hosts":{{"app":{{"target":"from-stack"}}}},"config":{{}}}}' ;;
                *data.nix*) printf '%s\n' '{{"hosts":{{"app":{{"target":"plain-data"}}}},"config":{{}}}}' ;;
                *) return 64 ;;
              esac
            }}
            apply_configured_deploy_dependencies_json() {{ printf '%s\n' "$1"; }}
            load_deploy_config_json {functional} '' | jq -r .hosts.app.target
            load_deploy_config_json {data} '' | jq -r .hosts.app.target
            """
        )

        self.assertEqual(["from-stack", "plain-data"], result.stdout.splitlines())
        arguments = trace.read_text(encoding="utf-8")
        self.assertEqual(2, arguments.splitlines().count("--apply"))
        self.assertEqual(2, arguments.count("builtins.isFunction inventory"))
        self.assertEqual(2, arguments.count(str(config_dir)))

    def test_deploy_dependencies_reject_unknown_inventory_hosts(self):
        result = self.run_script(
            """
            merge_deploy_dependencies_json \
              '{"hosts":{"ci":{},"proxy":{}},"config":{}}' \
              '{"ci":["missing"]}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("name an unknown host", result.stderr)

    def test_deploy_concurrency_splits_levels_by_topmost_parent(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_PARALLEL_JOBS=8
            NIXBOT_PARALLEL_JOBS_PER_DOMAIN=2
            NIXBOT_HOSTS_JSON='{
              "parent": {},
              "app": {"parent":"parent"},
              "db": {"parent":"parent"},
              "worker": {"parent":"parent"},
              "other-parent": {},
              "other-a": {"parent":"other-parent"},
              "other-b": {"parent":"other-parent"},
              "independent": {}
            }'
            capacity_bound_host_levels_json \
              '[["app","db","worker","other-a","other-b","independent"]]'
            """
        )

        self.assertEqual(
            [
                ["app", "db", "other-a", "other-b", "independent"],
                ["worker"],
            ],
            json.loads(result.stdout),
        )

    def test_deploy_domain_uses_topmost_parent_and_ignores_dependencies(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "root": {},
              "parent": {"parent":"root"},
              "dependency": {},
              "app": {"parent":"parent","deps":["dependency"]}
            }'
            host_deploy_domain app
            host_deploy_domain dependency
            """
        )

        self.assertEqual(["parent:root", "parent:dependency"], result.stdout.splitlines())

    def test_deploy_domain_rejects_parent_cycles(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOSTS_JSON='{
              "app": {"parent":"db"},
              "db": {"parent":"app"}
            }'
            host_deploy_domain app
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn(
            "Host parent cycle detected while resolving deploy domain for app: app",
            result.stderr,
        )

    def test_runtime_line_state_persists_marks_and_keeps_cache_in_sync(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_STATE_LOCK_TIMEOUT=1
            ensure_tmp_dir
            CACHE=''
            if line_state_mark_new seen alpha CACHE; then printf 'alpha-new\n'; fi
            if ! line_state_mark_new seen alpha CACHE; then printf 'alpha-duplicate\n'; fi
            line_state_mark seen beta CACHE
            if line_state_contains seen beta CACHE; then printf 'beta-present\n'; fi
            line_state_clear seen alpha CACHE
            if ! line_state_contains seen alpha CACHE; then printf 'alpha-cleared\n'; fi
            printf 'cache=%s\n' "$CACHE"
            cat "$(runtime_state_file seen)"
            """
        )

        self.assertEqual(
            [
                "alpha-new",
                "alpha-duplicate",
                "beta-present",
                "alpha-cleared",
                "cache=beta",
                "beta",
            ],
            result.stdout.splitlines(),
        )

    def test_cleanup_removes_success_runtime_and_empty_diag_dirs(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_DIAG_KEEP_ROOT={self.work_dir / "diag-keep"}
            ensure_tmp_dir
            runtime_dir="$RUNTIME_WORK_DIR"
            diag_dir="$NIXBOT_DIAG_DIR"
            cleanup
            [ ! -e "$runtime_dir" ] && printf 'runtime-gone\n'
            [ ! -e "$diag_dir" ] && printf 'diag-gone\n'
            [ ! -e "$NIXBOT_DIAG_KEEP_ROOT" ] && printf 'keep-root-gone\n'
            """
        )

        self.assertEqual(
            ["runtime-gone", "diag-gone", "keep-root-gone"],
            result.stdout.splitlines(),
        )

    def test_cleanup_discards_empty_kept_diag_dir(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_DIAG_KEEP_ROOT={self.work_dir / "diag-keep"}
            ensure_tmp_dir
            runtime_dir="$RUNTIME_WORK_DIR"
            diag_dir="$NIXBOT_DIAG_DIR"
            NIXBOT_KEEP_DIAG_DIR=1
            cleanup
            [ ! -e "$runtime_dir" ] && printf 'runtime-gone\n'
            [ ! -e "$diag_dir" ] && printf 'diag-gone\n'
            [ ! -e "$NIXBOT_DIAG_KEEP_ROOT" ] && printf 'keep-root-gone\n'
            """
        )

        self.assertEqual(
            ["runtime-gone", "diag-gone", "keep-root-gone"],
            result.stdout.splitlines(),
        )
        self.assertNotIn("Logs kept at:", result.stderr)

    def test_cleanup_preserves_nonempty_kept_diag_dir(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_DIAG_KEEP_ROOT={self.work_dir / "diag-keep"}
            ensure_tmp_dir
            runtime_dir="$RUNTIME_WORK_DIR"
            diag_name="$(basename "$NIXBOT_DIAG_DIR")"
            printf 'failure log\n' >"$NIXBOT_DIAG_DIR/failure.log"
            NIXBOT_KEEP_DIAG_DIR=1
            cleanup
            [ ! -e "$runtime_dir" ] && printf 'runtime-gone\n'
            [ -f "$NIXBOT_DIAG_KEEP_ROOT/$diag_name/failure.log" ] && printf 'diag-kept\n'
            cat "$NIXBOT_DIAG_KEEP_ROOT/$diag_name/failure.log"
            """
        )

        self.assertEqual(
            ["runtime-gone", "diag-kept", "failure log"],
            result.stdout.splitlines(),
        )
        self.assertIn("Logs kept at:", result.stderr)

    def test_cleanup_continues_after_best_effort_helper_failure(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_DIAG_KEEP_ROOT={self.work_dir / "diag-keep"}
            ensure_tmp_dir
            runtime_dir="$RUNTIME_WORK_DIR"
            cleanup_repo_worktree() {{ return 1; }}
            cleanup
            [ ! -e "$runtime_dir" ] && printf 'runtime-gone\n'
            """
        )

        self.assertEqual(["runtime-gone"], result.stdout.splitlines())

    def test_cleanup_preserves_errexit_for_direct_callers(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_DIAG_KEEP_ROOT={self.work_dir / "diag-keep"}
            ensure_tmp_dir
            cleanup
            case "$-" in
              *e*) printf 'errexit-on\n' ;;
              *) printf 'errexit-off\n' ;;
            esac
            """
        )

        self.assertEqual(["errexit-on"], result.stdout.splitlines())

    def test_active_deploy_and_activation_markers_use_hashed_runtime_paths(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            ensure_tmp_dir
            register_active_deploy app
            register_deploy_job_pid app 4242
            mark_deploy_activation_started app
            active_deploys_registered && printf 'active\n'
            deploy_jobs_started || printf 'not-started\n'
            mark_deploy_job_started
            deploy_jobs_started && printf 'started\n'
            printf '%s\n' "$(cat "$(active_deploy_registry_file app)")"
            printf '%s\n' "$(cat "$(deploy_job_registry_file 4242)")"
            printf '%s\n' "$(cat "$(deploy_activation_marker_file app)")"
            deploy_activation_unit_name app
            rollback_activation_unit_name app
            unregister_active_deploy app
            active_deploys_registered || printf 'inactive\n'
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual(
            ["active", "not-started", "started", "app", "app", "app"],
            lines[:6],
        )
        self.assertRegex(lines[6], r"^nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}$")
        self.assertRegex(lines[7], r"^nixbot-rollback-to-configuration-test\.id-[0-9a-f]{16}$")
        self.assertEqual("inactive", lines[8])

    def test_rollback_host_to_snapshot_command_and_transport_failure_verification(self):
        cmd_file = self.work_dir / "rollback-cmd"
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            prepare_deploy_context() {{ return 0; }}
            read_prepared_current_system_path_without_control_master() {{
              return 1
            }}
            wait_for_in_flight_deploy_activation() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            reconcile_rollback_managed_user_targets() {{ printf 'converge:%s\n' "$1"; }}
            report_activation_lock_contention_if_present() {{ return 0; }}
            host_boot_is_container() {{ return 1; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref='client_loop: send disconnect: Broken pipe'
              return 255
            }}
            verify_rollback_target_state() {{
              printf 'verify:%s:%s\n' "$1" "$2"
              return "$VERIFY_ROLLBACK_RC"
            }}
            set +e
            VERIFY_ROLLBACK_RC=0
            rollback_host_to_snapshot app '/nix/store/snapshot path'
            printf 'verified-rc:%s\n' "$?"
            VERIFY_ROLLBACK_RC=1
            rollback_host_to_snapshot app '/nix/store/snapshot path'
            printf 'failed-rc:%s\n' "$?"
            set -e
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("verify:app:/nix/store/snapshot path", lines[0])
        self.assertEqual("converge:app", lines[1])
        self.assertEqual("verified-rc:0", lines[2])
        self.assertEqual("verify:app:/nix/store/snapshot path", lines[3])
        self.assertEqual("failed-rc:255", lines[4])
        command = lines[5]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)
        self.assertIn("--expand-environment=no", command)
        self.assertIn("--collect --no-block --no-ask-password --quiet", command)
        self.assertNotIn(" --wait ", command)
        self.assertNotIn(" --pipe ", command)
        self.assertLess(command.index(" --no-block "), command.index("nixbot-activation-observer"))
        self.assertIn("--service-type=exec", command)
        self.assertRegex(command, r"--unit=nixbot-rollback-to-configuration-test\.id-[0-9a-f]{16}")
        self.assertIn("/run/current-system/sw/bin/bash -c", command)
        self.assertIn("/run/current-system/sw/bin/base64", command)
        self.assertIn("/run/current-system/sw/bin/tee", command)
        self.assertIn("--output-error=warn-nopipe", command)
        self.assertIn("nixbot-activation", command)
        self.assertIn("nixbot-activation-observer", command)
        self.assertNotIn(" -lc ", command)
        self.assertNotIn("$'", command)

    def test_rollback_preserves_signal_and_nontransport_failures_without_verification(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            prepare_deploy_context() {{ return 0; }}
            wait_for_in_flight_deploy_activation() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            report_activation_lock_contention_if_present() {{ return 0; }}
            host_boot_is_container() {{ return 1; }}
            reconcile_rollback_managed_user_targets() {{ return 0; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              out_ref="$ROLLBACK_OUTPUT"
              return "$ROLLBACK_RC"
            }}
            verify_rollback_target_state() {{ printf 'unexpected-verify\\n'; }}
            set +e
            ROLLBACK_OUTPUT='client_loop: send disconnect: Broken pipe'
            ROLLBACK_RC=143
            rollback_host_to_snapshot app /nix/store/snapshot
            printf 'signal-rc:%s\\n' "$?"
            ROLLBACK_OUTPUT='switch-to-configuration failed'
            ROLLBACK_RC=42
            rollback_host_to_snapshot app /nix/store/snapshot
            printf 'nontransport-rc:%s\\n' "$?"
            ROLLBACK_OUTPUT='[generation-admission] rejected-before-switch'
            ROLLBACK_RC=255
            rollback_host_to_snapshot app /nix/store/snapshot
            printf 'admission-rc:%s\\n' "$?"
            """
        )

        self.assertEqual(
            ["signal-rc:143", "nontransport-rc:42", "admission-rc:255"],
            result.stdout.splitlines(),
        )
        self.assertNotIn("unexpected-verify", result.stdout)

    def test_health_rollback_skips_same_generation_activation(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            prepare_deploy_context() {{ return 0; }}
            wait_for_in_flight_deploy_activation() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            read_prepared_current_system_path_for_activation_verification() {{
              printf '/nix/store/snapshot\n'
            }}
            activation_post_promote_bootloader_goal() {{
              printf 'unexpected-activation\n'
              return 1
            }}
            NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK=1
            rollback_host_to_snapshot app /nix/store/snapshot
            """
        )

        self.assertEqual(0, result.returncode, result.stderr)
        self.assertNotIn("unexpected-activation", result.stdout)
        self.assertIn("skipping same-generation activation", result.stderr)

    def test_health_rollback_scopes_matching_snapshot_policy(self):
        result = self.run_script(
            """
            init_vars
            rollback_hosts_to_snapshots() {
              printf 'during=%s\n' "${NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK:-0}"
            }
            rollback_failed_health_hosts snapshots logs statuses app
            printf 'after=%s\n' "${NIXBOT_SKIP_MATCHING_SNAPSHOT_ROLLBACK:-0}"
            """
        )

        self.assertEqual(["during=1", "after=0"], result.stdout.splitlines())

    def test_parallel_rollback_activation_uses_wait_guard_and_shared_lock(self):
        cmd_file = self.work_dir / "parallel-rollback-cmd"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            prepare_deploy_context() {{ return 0; }}
            read_prepared_current_system_path_without_control_master() {{
              return 1
            }}
            wait_for_in_flight_deploy_activation() {{ printf 'deploy-wait:%s\\n' "$1"; }}
            wait_for_in_flight_nixbot_activation() {{ printf 'nixbot-wait:%s:%s:%s\\n' "$1" "$2" "$3"; }}
            host_boot_is_container() {{ return 1; }}
            reconcile_rollback_managed_user_targets() {{ return 0; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref=''
              return 0
            }}
            rollback_host_to_snapshot app '/nix/store/snapshot path'
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("deploy-wait:app", lines[0])
        self.assertRegex(
            lines[1],
            r"^nixbot-wait:app:nixbot-rollback-to-configuration-test\.id-[0-9a-f]{16}\.service:rollback$",
        )
        command = lines[2]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)

    def test_rollback_reconvergence_starts_ready_targets_without_restarting_aggregate(self):
        result = self.run_script(
            """
            init_vars
            command="$(emit_remote_function_command \
              '_remote_reconcile_managed_user_targets' \
              _remote_reconcile_managed_user_targets)"
            bash -n <<<"$command"
            printf '%s' "$command"
            """
        )

        self.assertIn("*-ready.target", result.stdout)
        self.assertIn('systemctl --user start "${ready_targets[@]}"', result.stdout)
        self.assertIn('systemctl start "user@${uid}.service"', result.stdout)
        self.assertNotIn("systemctl --user restart", result.stdout)
        self.assertNotIn('systemctl --user start "${managed_unit}"', result.stdout)

    def test_rollback_fails_when_managed_user_targets_do_not_reconverge(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            prepare_deploy_context() {{ return 0; }}
            wait_for_in_flight_deploy_activation() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            host_boot_is_container() {{ return 1; }}
            run_activation_with_progress() {{ return 0; }}
            reconcile_rollback_managed_user_targets() {{ return 1; }}
            set +e
            rollback_host_to_snapshot app /nix/store/snapshot
            printf 'rc:%s\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("managed user services did not reconverge", result.stderr)

    def test_host_local_lock_waits_for_existing_holder(self):
        sequence_file = self.work_dir / "host-local-lock-sequence"
        lock_file = self.work_dir / "nixbot-host-local.lock.d"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_HOST_LOCAL_LOCK_PATH={lock_file}
            lock_file="$(host_local_lock_path)"
            release_file={self.work_dir / "release-host-local-lock"}
            sequence_file={sequence_file}
            (
              mkdir -p -m 0755 "$lock_file"
              exec 9<"$lock_file"
              flock 9
              printf 'holder-acquired\\n' >>"$sequence_file"
              while [ ! -e "$release_file" ]; do sleep 0.05; done
              printf 'holder-release\\n' >>"$sequence_file"
            ) &
            holder_pid="$!"
            for _ in $(seq 1 100); do
              [ -s "$sequence_file" ] && break
              sleep 0.05
            done
            printf 'parent-before\\n' >>"$sequence_file"
            ( sleep 0.2; touch "$release_file" ) &
            acquire_host_local_lock deploy
            printf 'parent-acquired\\n' >>"$sequence_file"
            release_host_local_lock
            wait "$holder_pid"
            cat "$sequence_file"
            """
        )

        self.assertEqual(
            ["holder-acquired", "parent-before", "holder-release", "parent-acquired"],
            result.stdout.splitlines(),
        )
        self.assertRegex(
            result.stderr,
            r"waiting for another host-local nixbot action before deploy at "
            r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{4}",
        )
        self.assertRegex(
            result.stderr,
            r"previous host-local nixbot action finished after \d+s; proceeding with deploy at "
            r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{4}",
        )

    def test_host_local_lock_directory_persists_across_waiter_handoff(self):
        lock_dir = self.work_dir / "nixbot-host-local.lock.d"
        sequence_file = self.work_dir / "host-local-lock-handoff"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_HOST_LOCAL_LOCK_PATH={lock_dir}
            sequence_file={sequence_file}
            waiter_acquired={self.work_dir / "waiter-acquired"}
            release_waiter={self.work_dir / "release-waiter"}

            prepare_host_local_lock_path
            printf 'mode:%s\\n' "$(stat -c %a "$NIXBOT_HOST_LOCAL_LOCK_PATH")" >>"$sequence_file"
            exec 9<"$NIXBOT_HOST_LOCAL_LOCK_PATH"
            flock 9
            printf 'holder-acquired\\n' >>"$sequence_file"

            (
              acquire_host_local_lock waiter
              printf 'waiter-acquired\\n' >>"$sequence_file"
              touch "$waiter_acquired"
              while [ ! -e "$release_waiter" ]; do sleep 0.05; done
              printf 'waiter-release\\n' >>"$sequence_file"
              release_host_local_lock
            ) &
            waiter_pid="$!"

            flock -u 9
            exec 9<&-
            for _ in $(seq 1 100); do
              [ -e "$waiter_acquired" ] && break
              sleep 0.05
            done

            (
              acquire_host_local_lock contender
              printf 'contender-acquired\\n' >>"$sequence_file"
              release_host_local_lock
            ) &
            contender_pid="$!"
            sleep 0.2
            if ! grep -q contender-acquired "$sequence_file"; then
              printf 'contender-waiting\\n' >>"$sequence_file"
            fi
            touch "$release_waiter"
            wait "$waiter_pid" "$contender_pid"

            acquire_host_local_lock cleanup
            cleanup_core 1
            [ -d "$NIXBOT_HOST_LOCAL_LOCK_PATH" ] && printf 'directory-persists\\n' >>"$sequence_file"
            cat "$sequence_file"
            """
        )

        self.assertEqual(
            [
                "mode:755",
                "holder-acquired",
                "waiter-acquired",
                "contender-waiting",
                "waiter-release",
                "contender-acquired",
                "directory-persists",
            ],
            result.stdout.splitlines(),
        )

    def test_deploy_request_action_wraps_major_actions_with_host_local_lock(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            acquire_host_local_lock() { printf 'lock:%s\\n' "$1"; }
            release_host_local_lock() { printf 'unlock\\n'; }
            run_hosts() {
              printf 'run:%s\\n' "$1"
              return 7
            }
            set +e
            run_deploy_request_action '["zeta","alpha"]'
            printf 'rc:%s\\n' "$?"
            set -e
            """
        )

        self.assertEqual(
            ["lock:deploy", 'run:["zeta","alpha"]', "unlock", "rc:7"],
            result.stdout.splitlines(),
        )

    def test_exit_cleanup_has_no_remote_build_retention_cleanup(self):
        result = self.run_script(
            """
            init_vars
            terminate_background_jobs() { printf 'terminate\n'; }
            release_host_local_lock() { printf 'lock\n'; }
            restore_initial_tty_state() { :; }
            log_group_end_all() { :; }
            cleanup_repo_worktree() { printf 'worktree\n'; }
            RUNTIME_WORK_DIR=''
            NIXBOT_DIAG_DIR=''
            RUNTIME_WORK_ROOT="$PWD/missing-runtime-root"
            RUNTIME_WORK_FALLBACK_ROOT="$PWD/missing-runtime-fallback"
            NIXBOT_DIAG_KEEP_ROOT="$PWD/missing-diag-root"
            cleanup_core 1
            """
        )
        self.assertEqual(
            ["terminate", "lock", "worktree"],
            result.stdout.splitlines(),
        )

    def test_exit_cleanup_releases_recorded_candidate_leases(self):
        runtime = self.work_dir / "runtime"
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_DIR={runtime}
            RUNTIME_WORK_ROOT={runtime}-root
            RUNTIME_WORK_FALLBACK_ROOT={runtime}-fallback
            NIXBOT_DIAG_KEEP_ROOT={runtime}-diagnostics
            NIXBOT_DIAG_DIR=''
            mkdir -p "$RUNTIME_WORK_DIR/acquired-candidates"
            printf '/nix/store/new-system\n' >"$RUNTIME_WORK_DIR/acquired-candidates/app.path"
            terminate_background_jobs() {{ printf 'terminate\n'; }}
            release_acquired_candidates() {{
              printf 'release:%s:%s\n' "$1" "$2"
              rm -f "$1/$2.path"
            }}
            release_host_local_lock() {{ printf 'lock\n'; }}
            restore_initial_tty_state() {{ :; }}
            log_group_end_all() {{ :; }}
            cleanup_repo_worktree() {{ printf 'worktree\n'; }}
            cleanup_core 130
            """
        )

        self.assertEqual(
            [
                "terminate",
                f"release:{runtime}/acquired-candidates:app",
                "lock",
                "worktree",
            ],
            result.stdout.splitlines(),
        )

    def test_skip_global_lock_allows_action_without_host_local_mutex(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            SKIP_HOST_LOCAL_ACTION_LOCK=1
            acquire_host_local_lock() { printf 'unexpected-lock:%s\\n' "$1"; }
            release_host_local_lock() { printf 'unexpected-unlock\\n'; }
            run_hosts() {
              printf 'run:%s\\n' "$1"
              return 7
            }
            set +e
            run_deploy_request_action '["zeta","alpha"]'
            printf 'rc:%s\\n' "$?"
            set -e
            """
        )

        self.assertEqual(
            ['run:["zeta","alpha"]', "rc:7"],
            result.stdout.splitlines(),
        )

    def test_host_local_lock_action_classification(self):
        result = self.run_script(
            """
            init_vars
            for action in run deploy build dev-build tf tf-dns tf-platform tf-apps tf/app clean; do
              ACTION="$action"
              if action_needs_host_local_lock; then
                printf 'lock:%s\\n' "$action"
              fi
            done
            for action in check-bootstrap list-hosts list-groups; do
              ACTION="$action"
              if ! action_needs_host_local_lock; then
                printf 'pass:%s\\n' "$action"
              fi
            done
            """
        )

        self.assertEqual(
            [
                "lock:run",
                "lock:deploy",
                "lock:build",
                "lock:dev-build",
                "lock:tf",
                "lock:tf-dns",
                "lock:tf-platform",
                "lock:tf-apps",
                "lock:tf/app",
                "lock:clean",
                "pass:check-bootstrap",
                "pass:list-hosts",
                "pass:list-groups",
            ],
            result.stdout.splitlines(),
        )

    def test_skip_global_lock_only_changes_action_lock_classification(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            SKIP_HOST_LOCAL_ACTION_LOCK=1
            action_needs_host_local_lock && printf 'needs-action-lock\\n'
            action_should_acquire_host_local_lock || printf 'skip-action-lock\\n'
            """
        )

        self.assertEqual(
            ["needs-action-lock", "skip-action-lock"],
            result.stdout.splitlines(),
        )

    def test_host_local_activation_lock_is_reentrant_for_self_target_execution(self):
        lock_file = self.work_dir / "nixbot-host-local.lock.d"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            NIXBOT_HOST_LOCAL_LOCK_PATH={lock_file}
            PREP_DEPLOY_LOCAL_EXEC=0
            host_local_activation_lock_command activation-command
            PREP_DEPLOY_LOCAL_EXEC=1
            NIXBOT_HOST_LOCAL_LOCK_FD=9
            host_local_activation_lock_command activation-command
            PREP_DEPLOY_LOCAL_EXEC=0
            PREP_DEPLOY_SELF_TARGET=1
            host_local_activation_lock_command activation-command
            """
        )

        lines = result.stdout.splitlines()
        self.assertIn("nixbot-activation-lock", lines[0])
        self.assertNotIn(" && ", lines[0])
        self.assertTrue(lines[0].endswith(" activation-command"))
        self.assertEqual(["activation-command", "activation-command"], lines[1:])

    def test_address_match_marks_controller_deploy_as_self_target(self):
        result = self.run_script(
            """
            init_vars
            CURRENT_HOST_ALIASES=(abird-ci)
            CURRENT_HOST_ADDRESSES=(127.0.0.1 10.10.30.80)
            NIXBOT_HOST_LOCAL_LOCK_FD=9

            local_host_matches_identifier 10.10.30.80
            PREP_DEPLOY_SELF_TARGET=1
            host_local_activation_lock_command activation-command
            """
        )

        self.assertEqual("activation-command", result.stdout.strip())

    def test_skip_global_lock_does_not_skip_activation_lock_command(self):
        lock_file = self.work_dir / "nixbot-host-local.lock.d"
        result = self.run_script(
            f"""
            init_vars
            SKIP_HOST_LOCAL_ACTION_LOCK=1
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            NIXBOT_HOST_LOCAL_LOCK_PATH={lock_file}
            PREP_DEPLOY_LOCAL_EXEC=0
            host_local_activation_lock_command activation-command
            """
        )

        command = result.stdout.strip()
        self.assertIn("nixbot-activation-lock", command)
        self.assertNotIn(" && ", command)
        self.assertTrue(command.endswith(" activation-command"))

    def test_host_local_activation_lock_cannot_escape_its_supervisor(self):
        lock_file = self.work_dir / "nixbot-host-local.lock.d"
        marker = self.work_dir / "activation-ran"
        remote_bin = self.work_dir / "remote-bin"
        supervisor = self.work_dir / "fake-systemd-run"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            NIXBOT_HOST_LOCAL_LOCK_PATH={lock_file}
            PREP_DEPLOY_LOCAL_EXEC=0
            mkdir -p {remote_bin}
            ln -s "$(command -v install)" {remote_bin}/install
            ln -s "$(command -v flock)" {remote_bin}/flock
            REMOTE_SYSTEM_BIN_DIR={remote_bin}
            REMOTE_SYSTEM_BASH="$(command -v bash)"
            target="$(shell_quote_argv "$REMOTE_SYSTEM_BASH" -c 'printf reached >"$1"' nixbot-test {marker})"
            supervised="$(host_local_activation_lock_command "$target")"

            bash -c "$supervised"
            test -s {marker}
            test -d {lock_file}
            rm {marker}

            printf '#!%s\nexit 0\n' "$REMOTE_SYSTEM_BASH" >{supervisor}
            chmod +x {supervisor}
            supervisor_command="$(shell_quote_argv {supervisor}) $supervised"
            bash -c "$supervisor_command"
            test ! -e {marker}
            printf 'contained\n'
            """
        )

        self.assertEqual("contained", result.stdout.strip())

    def test_wait_for_in_flight_deploy_activation_waits_then_proceeds(self):
        count_file = self.work_dir / "call-count"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=1200
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=180
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            : >{count_file}
            deploy_activation_unit_state() {{
              local n
              n=$(($(cat {count_file}) + 1))
              printf '%s' "$n" >{count_file}
              if [ "$n" -lt 3 ]; then
                printf 'active'
              else
                printf 'inactive'
              fi
              return 0
            }}
            sleep_for_retry_or_signal() {{ return 0; }}
            set +e
            wait_for_in_flight_deploy_activation app
            printf 'wait-rc:%s\n' "$?"
            set -e
            printf 'calls:%s\n' "$(cat {count_file})"
            """
        )
        lines = result.stdout.splitlines()
        self.assertEqual("wait-rc:0", lines[-2])
        self.assertEqual("calls:3", lines[-1])
        self.assertIn("waiting for in-flight deploy activation", result.stderr)
        self.assertIn("in-flight deploy activation settled", result.stderr)

    def test_wait_for_in_flight_deploy_activation_proceeds_when_unit_absent(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=1200
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=180
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            deploy_activation_unit_state() {{ printf ''; return 0; }}
            sleep_for_retry_or_signal() {{ return 0; }}
            set +e
            wait_for_in_flight_deploy_activation app
            printf 'wait-rc:%s\n' "$?"
            set -e
            """
        )
        lines = result.stdout.splitlines()
        self.assertEqual("wait-rc:0", lines[-1])

    def test_remote_active_nixbot_activation_units_excludes_current_unit(self):
        result = self.run_script(
            """
            init_vars
            run_prepared_root_command_without_control_master() {
              cat <<'EOF_UNITS'
nixbot-switch-to-configuration-current.service loaded active running current
nixbot-rollback-to-configuration-old.service loaded active running old
EOF_UNITS
            }
            remote_active_nixbot_activation_units nixbot-switch-to-configuration-current.service
            """
        )

        self.assertEqual(
            ["nixbot-rollback-to-configuration-old.service loaded active running old"],
            result.stdout.splitlines(),
        )

    def test_wait_for_in_flight_nixbot_activation_waits_for_other_units(self):
        count_file = self.work_dir / "nixbot-activation-count"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            tick=0
            printf '0\\n' > {count_file}
            date() {{
              if [ "${{1:-}}" = "+%s" ]; then
                printf '%s\\n' "$tick"
              else
                command date "$@"
              fi
            }}
            remote_active_nixbot_activation_units() {{
              local n
              n=$(($(cat {count_file}) + 1))
              printf '%s\\n' "$n" > {count_file}
              if [ "$n" -lt 3 ]; then
                printf '%s\\n' 'nixbot-rollback-to-configuration-old.service loaded active running old'
              fi
            }}
            sleep_for_retry_or_signal() {{
              printf 'sleep:%s\\n' "$1"
              tick=$((tick + 5))
              return 0
            }}
            wait_for_in_flight_nixbot_activation app nixbot-switch-to-configuration-current.service deploy
            printf 'rc:%s calls:%s\\n' "$?" "$(cat {count_file})"
            """
        )

        self.assertEqual(["sleep:5", "sleep:5", "rc:0 calls:3"], result.stdout.splitlines())
        self.assertIn("waiting for other nixbot activation unit(s) before deploy", result.stderr)
        self.assertIn("other nixbot activation units settled after 10s", result.stderr)

    def test_dry_run_skips_nixbot_activation_wait_probe(self):
        result = self.run_script(
            """
            init_vars
            DRY_RUN=1
            remote_active_nixbot_activation_units() {
              printf 'unexpected probe\n'
              return 1
            }
            wait_for_in_flight_nixbot_activation \
              app \
              nixbot-switch-to-configuration-current.service \
              deploy
            printf 'done\n'
            """
        )

        self.assertEqual("done", result.stdout.strip())
        self.assertEqual("", result.stderr)

    def test_nixbot_activation_command_promotes_profile_after_successful_switch(self):
        result = self.run_script(
            """
            init_vars
            nixbot_activation_command '/nix/store/system path' switch 1 boot 1
            """
        )

        command = result.stdout
        switch_index = command.index('NIXOS_INSTALL_BOOTLOADER=0 "${system_path}/bin/switch-to-configuration" "${goal}"')
        profile_index = command.index('"${nix_env_path}" -p /nix/var/nix/profiles/system --set')
        boot_index = command.index('NIXOS_INSTALL_BOOTLOADER=1 "${system_path}/bin/switch-to-configuration" "${post_promote_bootloader_goal}"')
        restart_index = command.index('"${control}" restart-managed')
        self.assertLess(switch_index, profile_index)
        self.assertLess(profile_index, boot_index)
        self.assertLess(boot_index, restart_index)
        self.assertIn("post_promote_bootloader_goal=boot", command)
        self.assertIn("restart_managed=1", command)
        self.assertIn('NIX_PODMAN_COMPOSE_CONTROL_REGISTRY="${registry}"', command)
        self.assertIn('nix_env_path="${system_path}/sw/bin/nix-env"', command)
        self.assertIn('system path is missing nix-env: ${nix_env_path}', command)

    def test_nixbot_activation_command_skips_bootloader_for_containers(self):
        result = self.run_script(
            """
            init_vars
            nixbot_activation_command '/nix/store/container system' switch 1 ''
            """
        )

        command = result.stdout
        self.assertIn('NIXOS_INSTALL_BOOTLOADER=0 "${system_path}/bin/switch-to-configuration" "${goal}"', command)
        self.assertIn('"${nix_env_path}" -p /nix/var/nix/profiles/system --set', command)
        self.assertIn("post_promote_bootloader_goal=''", command)
        self.assertIn('if [ -n "${post_promote_bootloader_goal}" ]; then', command)

    def test_rollback_activation_uses_current_generation_projection_admission(self):
        result = self.run_script(
            """
            init_vars
            nixbot_activation_command '/nix/store/rollback snapshot' switch 1 '' 0 rollback
            """
        )

        command = result.stdout
        admission_index = command.index(
            'ABIRD_HOST_AGENT_GENERATION_PREFLIGHT_OUTPUT=quiet "${admission_program}" "${system_path}" "${goal}" "${admission_mode}"'
        )
        switch_index = command.index(
            'NIXOS_INSTALL_BOOTLOADER=0 "${system_path}/bin/switch-to-configuration" "${goal}"'
        )
        self.assertLess(admission_index, switch_index)
        self.assertIn("admission_mode=rollback", command)
        self.assertIn(
            "current_generation_preflight=/run/current-system/sw/bin/abird-host-agent-generation-preflight",
            command,
        )
        self.assertIn("refusing automatic rollback because projection safety cannot be proven", command)
        self.assertLess(command.index("reject_generation_admission"), switch_index)

    def test_candidate_generation_admission_is_reusable_without_switching(self):
        result = self.run_script(
            """
            init_vars
            nixbot_generation_admission_command '/nix/store/candidate system' switch normal
            """
        )

        command = result.stdout
        self.assertIn("system_path=/nix/store/candidate\\ system", command)
        self.assertIn(
            "current_generation_preflight=/run/current-system/sw/bin/abird-host-agent-generation-preflight",
            command,
        )
        self.assertIn(
            '"${admission_program}" "${system_path}" "${goal}" "${admission_mode}"',
            command,
        )
        self.assertNotIn("NIXOS_INSTALL_BOOTLOADER", command)

    def test_first_interface_activation_defers_candidate_acquisition(self):
        root = self.work_dir / "first-interface-acquisition"
        current = root / "current-system"
        target = root / "target-system"
        switch = target / "bin/switch-to-configuration"
        registry = target / "etc/abird-host-agent/generation-admission-registry.json"
        current.mkdir(parents=True)
        switch.parent.mkdir(parents=True)
        registry.parent.mkdir(parents=True)
        switch.write_text("#!/bin/sh\\nexit 0\\n")
        switch.chmod(0o700)
        registry.write_text("{}\\n")

        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            GOAL=switch
            REMOTE_CURRENT_SYSTEM_PATH={current}
            run_prepared_root_command() {{ bash -c "$1"; }}
            run_prepared_root_command_with_retry() {{ printf 'unexpected-acquisition\\n'; return 99; }}
            run_candidate_generation_admission {target}
            run_pre_activation_podman_image_pulls app {target}
            run_pre_activation_ai_model_prefetch app {target}
            printf 'deferred:%s\\n' "${{CANDIDATE_ACQUISITION_DEFERRED:-0}}"
            """
        )

        self.assertEqual("deferred:1", result.stdout.strip())
        self.assertNotIn("unexpected-acquisition", result.stdout)
        self.assertIn(
            "[prefetch-podman-image] deferred node=app reason=first-activation",
            result.stderr,
        )
        self.assertIn(
            "[prefetch-ai-model] deferred node=app reason=first-activation",
            result.stderr,
        )

    def test_boot_activation_dispatches_admission_before_persisting(self):
        root = self.work_dir / "boot-admission"
        current = root / "current-system"
        target = root / "target-system"
        admission_calls = root / "admission-calls"
        switch_calls = root / "switch-calls"
        profile_calls = root / "profile-calls"
        preflight = current / "sw/bin/abird-host-agent-generation-preflight"
        switch = target / "bin/switch-to-configuration"
        nix_env = target / "sw/bin/nix-env"
        preflight.parent.mkdir(parents=True)
        switch.parent.mkdir(parents=True)
        nix_env.parent.mkdir(parents=True)
        preflight.write_text(
            f"#!/bin/sh\nprintf '{{\"ok\":true}}\\n'\nprintf '%s|%s\\n' \"${{ABIRD_HOST_AGENT_GENERATION_PREFLIGHT_OUTPUT-<unset>}}\" \"$*\" > {admission_calls}\n"
        )
        switch.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" > {switch_calls}\n")
        nix_env.write_text(
            f"#!/bin/sh\nprintf '%s\\n' \"$*\" > {profile_calls}\n"
        )
        for program in (preflight, switch, nix_env):
            program.chmod(0o700)
        (target / "nixos-version").write_text("test\n")

        result = self.run_script(
            f"""
            init_vars
            REMOTE_CURRENT_SYSTEM_PATH={current}
            activation_script="$(nixbot_activation_command {target} boot 1 '')"
            bash -c "$activation_script"
            """,
        )

        self.assertEqual(f"quiet|{target} boot normal\n", admission_calls.read_text())
        self.assertEqual("boot\n", switch_calls.read_text())
        self.assertEqual(
            f"-p /nix/var/nix/profiles/system --set {target}\n",
            profile_calls.read_text(),
        )
        self.assertIn(
            f"[generation-admission] mode=normal admitted {target}", result.stderr
        )
        self.assertNotIn('{"ok":true}', result.stderr)

    def missing_preflight_rollback_fixture(self, mode="rollback", name=""):
        root = self.work_dir / name
        root.mkdir(exist_ok=True)
        fake_system = root / "rollback-system"
        current_system = root / "current-system"
        switch_marker = root / "switched"
        switch = fake_system / "bin/switch-to-configuration"
        switch.parent.mkdir(parents=True)
        current_system.mkdir()
        switch.write_text(
            f'#!/bin/sh\nprintf "%s\\n" "${{ABIRD_HOST_AGENT_GENERATION_ADMISSION_MODE-unset}}" > {switch_marker}\n'
        )
        switch.chmod(0o700)
        command = f"""
            init_vars
            REMOTE_CURRENT_SYSTEM_PATH={current_system}
            REMOTE_HOST_AGENT_CONFIG_DIR={root / "live-config"}
            REMOTE_HOST_AGENT_STATE_DIR={root / "live-state"}
            REMOTE_HOST_AGENT_RUNTIME_DIR={root / "live-runtime"}
            activation_script="$(nixbot_activation_command {fake_system} switch 0 '' 0 {mode})"
            set +e
            bash -c "$activation_script"
            printf 'rc:%s\n' "$?"
            set -e
            """
        return command, current_system, fake_system, switch_marker

    def test_rollback_activation_without_host_agent_switches(self):
        command, _, _, switch_marker = self.missing_preflight_rollback_fixture()
        result = self.run_script(command)

        self.assertEqual(["rc:0"], result.stdout.splitlines())
        self.assertTrue(switch_marker.exists())
        self.assertIn("no host-agent authority or state", result.stderr)

    def test_rollback_activation_without_current_generation_does_not_switch(self):
        command, current_system, _, switch_marker = self.missing_preflight_rollback_fixture()
        current_system.rmdir()
        result = self.run_script(command)

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertFalse(switch_marker.exists())
        self.assertIn("current generation is unavailable", result.stderr)

    def test_rollback_activation_without_current_projection_admission_does_not_switch(self):
        command, current_system, fake_system, switch_marker = self.missing_preflight_rollback_fixture()
        evidence_paths = [
            current_system / "etc/abird-host-agent",
            current_system / "sw/bin/abird-host-agent",
            current_system / "sw/bin/abird-host-agent-projection-preflight",
            current_system / "sw/bin/abird-host-agent-service-placement-preflight",
            current_system / "sw/bin/abird-host-agent-generation-preflight",
            fake_system / "etc/abird-host-agent",
            fake_system / "sw/bin/abird-host-agent",
            fake_system / "sw/bin/abird-host-agent-projection-preflight",
            fake_system / "sw/bin/abird-host-agent-service-placement-preflight",
            fake_system / "sw/bin/abird-host-agent-generation-preflight",
            self.work_dir / "live-config",
            self.work_dir / "live-state",
            self.work_dir / "live-runtime",
        ]
        for evidence in evidence_paths:
            for kind in ("file", "directory", "dangling-symlink"):
                with self.subTest(evidence=evidence.relative_to(self.work_dir), kind=kind):
                    evidence.parent.mkdir(parents=True, exist_ok=True)
                    if kind == "directory":
                        evidence.mkdir()
                    elif kind == "dangling-symlink":
                        evidence.symlink_to(self.work_dir / "missing")
                    else:
                        evidence.touch()
                    try:
                        result = self.run_script(command)
                        self.assertRegex(result.stdout.splitlines()[-1], r"^rc:[1-9][0-9]*$")
                        self.assertFalse(switch_marker.exists())
                    finally:
                        if kind == "directory":
                            evidence.rmdir()
                        else:
                            evidence.unlink()

    def test_rollback_activation_rejected_authority_does_not_switch(self):
        fake_system = self.work_dir / "rollback-system"
        current_system = self.work_dir / "current-system"
        switch_marker = self.work_dir / "switched"
        admission_args = self.work_dir / "admission-args"
        switch = fake_system / "bin/switch-to-configuration"
        preflight = current_system / "sw/bin/abird-host-agent-generation-preflight"
        switch.parent.mkdir(parents=True)
        preflight.parent.mkdir(parents=True)
        switch.write_text(f"#!/bin/sh\ntouch {switch_marker}\n")
        preflight.write_text(
            "#!/bin/sh\n"
            "printf '{\"ok\":false,\"reason\":\"denied\"}\\n'\n"
            f"printf '%s|%s\\n' \"${{ABIRD_HOST_AGENT_GENERATION_PREFLIGHT_OUTPUT-<unset>}}\" \"$*\" > {admission_args}\n"
            "exit 23\n"
        )
        switch.chmod(0o700)
        preflight.chmod(0o700)
        result = self.run_script(
            f"""
            init_vars
            REMOTE_CURRENT_SYSTEM_PATH={current_system}
            REMOTE_HOST_AGENT_CONFIG_DIR={self.work_dir / "live-config"}
            REMOTE_HOST_AGENT_STATE_DIR={self.work_dir / "live-state"}
            REMOTE_HOST_AGENT_RUNTIME_DIR={self.work_dir / "live-runtime"}
            activation_script="$(nixbot_activation_command {fake_system} switch 0 '' 0 rollback)"
            set +e
            bash -c "$activation_script"
            printf 'rc:%s\n' "$?"
            set -e
            test ! -e {switch_marker}
            """
        )

        self.assertEqual(["rc:23"], result.stdout.splitlines()[-1:])
        self.assertEqual(
            f"quiet|{fake_system} switch rollback\n", admission_args.read_text()
        )
        self.assertIn('{"ok":false,"reason":"denied"}', result.stderr)


    def test_generation_admission_runs_before_switch_and_preserves_rejection(self):
        for mode in ("normal", "rollback"):
            for status in (0, 23, 255):
                with self.subTest(mode=mode, status=status):
                    name = f"{mode}-{status}"
                    command, current, target, marker = self.missing_preflight_rollback_fixture(mode, name)
                    args = self.work_dir / name / "admission-args"
                    preflight = current / "sw/bin/abird-host-agent-generation-preflight"
                    preflight.parent.mkdir(parents=True)
                    preflight.write_text(
                        f'#!/bin/sh\nset -eu\nprintf "%s\\n" "$*" > {args}\n'
                        f'test ! -e {marker}\nexit {status}\n'
                    )
                    preflight.chmod(0o700)
                    legacy = preflight.with_name("abird-host-agent-projection-preflight")
                    legacy.write_text("#!/bin/sh\necho unexpected-legacy >&2\nexit 0\n")
                    legacy.chmod(0o700)
                    result = self.run_script(command)
                    self.assertEqual([f"rc:{status}"], result.stdout.splitlines())
                    self.assertEqual(f"{target} switch {mode}\n", args.read_text())
                    self.assertNotIn("unexpected-legacy", result.stderr)
                    if status == 0:
                        self.assertEqual(f"{mode}\n", marker.read_text())
                    else:
                        self.assertFalse(marker.exists())
                        self.assertIn("[generation-admission] rejected-before-switch", result.stderr)

    def test_current_dispatcher_scopes_legacy_target_rollback_compatibility(self):
        for mode, expected_current in (
            ("normal", "unset"),
            ("rollback", None),
        ):
            with self.subTest(mode=mode):
                name = f"dispatcher-legacy-target-{mode}"
                command, current, target, marker = self.missing_preflight_rollback_fixture(
                    mode, name
                )
                expected_current = expected_current or str(target)
                preflight = current / "sw/bin/abird-host-agent-generation-preflight"
                preflight.parent.mkdir(parents=True)
                preflight.write_text("#!/bin/sh\nexit 0\n")
                preflight.chmod(0o700)
                switch = target / "bin/switch-to-configuration"
                switch.write_text(
                    "#!/bin/sh\n"
                    f'printf "%s\\n" "${{ABIRD_HOST_AGENT_CURRENT_SYSTEM-unset}}" > {marker}\n'
                    f'printf "%s\\n" "${{ABIRD_HOST_AGENT_GENERATION_ADMISSION_MODE-unset}}" >> {marker}\n'
                    f'printf "%s\\n" "${{NIXOS_NO_CHECK-unset}}" >> {marker}\n'
                    f'printf "%s\\n" "unrelated-pre-switch-ran" >> {marker}\n'
                )
                switch.chmod(0o700)

                result = self.run_script(
                    command,
                    env={"ABIRD_HOST_AGENT_CURRENT_SYSTEM": "ambient-current-system"},
                )

                self.assertEqual(["rc:0"], result.stdout.splitlines())
                self.assertEqual(
                    [expected_current, mode, "unset", "unrelated-pre-switch-ran"],
                    marker.read_text().splitlines(),
                )
                if mode == "rollback":
                    self.assertIn(
                        "current dispatcher admitted pre-registry target",
                        result.stderr,
                    )
                else:
                    self.assertNotIn(
                        "current dispatcher admitted pre-registry target",
                        result.stderr,
                    )

    def test_current_dispatcher_does_not_mask_target_generation_interface(self):
        for interface in ("helper", "registry"):
            for kind in ("file", "directory", "dangling-symlink"):
                with self.subTest(interface=interface, kind=kind):
                    name = f"dispatcher-target-interface-{interface}-{kind}"
                    command, current, target, marker = self.missing_preflight_rollback_fixture(
                        "rollback", name
                    )
                    preflight = current / "sw/bin/abird-host-agent-generation-preflight"
                    preflight.parent.mkdir(parents=True)
                    preflight.write_text("#!/bin/sh\nexit 0\n")
                    preflight.chmod(0o700)
                    evidence = target / (
                        "sw/bin/abird-host-agent-generation-preflight"
                        if interface == "helper"
                        else "etc/abird-host-agent/generation-admission-registry.json"
                    )
                    evidence.parent.mkdir(parents=True)
                    if kind == "directory":
                        evidence.mkdir()
                    elif kind == "dangling-symlink":
                        evidence.symlink_to(self.work_dir / "missing")
                    else:
                        evidence.write_text("target interface evidence\n")
                    switch = target / "bin/switch-to-configuration"
                    switch.write_text(
                        "#!/bin/sh\n"
                        f'printf "%s\\n" "${{ABIRD_HOST_AGENT_CURRENT_SYSTEM-unset}}" > {marker}\n'
                    )
                    switch.chmod(0o700)

                    result = self.run_script(
                        command,
                        env={"ABIRD_HOST_AGENT_CURRENT_SYSTEM": "ambient-current-system"},
                    )

                    self.assertEqual(["rc:0"], result.stdout.splitlines())
                    self.assertEqual("unset\n", marker.read_text())

    def test_legacy_rollback_cannot_replace_missing_generation_interface(self):
        for mode in ("normal", "rollback"):
            for location in ("current", "target"):
                # A new target is a supported first normal deployment.
                if mode == "normal" and location == "target":
                    continue
                for interface in ("helper", "registry"):
                    for kind in ("file", "directory", "dangling-symlink"):
                        name = f"{mode}-{location}-{interface}-{kind}"
                        with self.subTest(name=name):
                            command, current, target, marker = self.missing_preflight_rollback_fixture(mode, name)
                            legacy = current / "sw/bin/abird-host-agent-projection-preflight"
                            legacy.parent.mkdir(parents=True)
                            legacy.write_text("#!/bin/sh\necho unexpected-legacy >&2\nexit 0\n")
                            legacy.chmod(0o700)
                            generation = current if location == "current" else target
                            evidence = generation / (
                                "sw/bin/abird-host-agent-generation-preflight" if interface == "helper"
                                else "etc/abird-host-agent/generation-admission-registry.json"
                            )
                            evidence.parent.mkdir(parents=True, exist_ok=True)
                            if kind == "directory":
                                evidence.mkdir(mode=0o600)
                            elif kind == "dangling-symlink":
                                evidence.symlink_to(self.work_dir / "missing")
                            else:
                                evidence.touch(mode=0o600)
                            result = self.run_script(command)
                            self.assertEqual(["rc:1"], result.stdout.splitlines())
                            self.assertFalse(marker.exists())
                            self.assertNotIn("unexpected-legacy", result.stderr)
                            self.assertIn("[generation-admission] rejected-before-switch", result.stderr)

    def test_legacy_rollback_preserves_current_placement_admission(self):
        for status in (0, 24):
            with self.subTest(status=status):
                name = f"placement-{status}"
                command, current, target, marker = self.missing_preflight_rollback_fixture(name=name)
                calls = self.work_dir / name / "admission-calls"
                placement = current / "sw/bin/abird-host-agent-service-placement-preflight"
                placement.parent.mkdir(parents=True)
                placement.write_text(
                    f'#!/bin/sh\nset -eu\nprintf "placement:%s\\n" "$*" >> {calls}\nexit {status}\n'
                )
                placement.chmod(0o700)
                projection = placement.with_name("abird-host-agent-projection-preflight")
                projection.write_text(
                    f'#!/bin/sh\nprintf "projection:%s\\n" "$*" >> {calls}\n'
                )
                projection.chmod(0o700)
                result = self.run_script(command)
                self.assertEqual([f"rc:{status}"], result.stdout.splitlines())
                expected = [f"placement:{target} switch rollback"]
                if status == 0:
                    expected.append(f"projection:{target} switch rollback")
                    self.assertTrue(marker.exists())
                else:
                    self.assertFalse(marker.exists())
                self.assertEqual(expected, calls.read_text().splitlines())

    def test_legacy_rollback_refuses_missing_placement_validator(self):
        for location in ("current", "target", "live"):
            for kind in ("file", "directory", "dangling-symlink"):
                name = f"placement-{location}-{kind}"
                with self.subTest(name=name):
                    command, current, target, marker = self.missing_preflight_rollback_fixture(name=name)
                    projection = current / "sw/bin/abird-host-agent-projection-preflight"
                    projection.parent.mkdir(parents=True)
                    projection.write_text("#!/bin/sh\necho unexpected-projection >&2\n")
                    projection.chmod(0o700)
                    root = self.work_dir / name
                    config = root / "live-config" if location == "live" else (
                        current if location == "current" else target
                    ) / "etc/abird-host-agent"
                    config.mkdir(parents=True)
                    contract = config / "service-placement-contract.json"
                    if kind == "directory":
                        contract.mkdir()
                    elif kind == "dangling-symlink":
                        contract.symlink_to(root / "missing")
                    else:
                        contract.touch()
                    result = self.run_script(command)
                    self.assertEqual(["rc:1"], result.stdout.splitlines())
                    self.assertFalse(marker.exists())
                    self.assertNotIn("unexpected-projection", result.stderr)

    def test_legacy_rollback_validates_with_current_helper(self):
        command, current, target, marker = self.missing_preflight_rollback_fixture()
        legacy = current / "sw/bin/abird-host-agent-projection-preflight"
        legacy.parent.mkdir(parents=True)
        legacy.write_text(f'#!/bin/sh\nset -eu\ntest "$*" = "{target} switch rollback"\n')
        legacy.chmod(0o700)
        target_legacy = target / "sw/bin/abird-host-agent-projection-preflight"
        target_legacy.parent.mkdir(parents=True)
        target_legacy.write_text("#!/bin/sh\necho unexpected-target-helper >&2\nexit 0\n")
        target_legacy.chmod(0o700)
        result = self.run_script(command)
        self.assertEqual(["rc:0"], result.stdout.splitlines())
        self.assertEqual("rollback\n", marker.read_text())
        self.assertNotIn("unexpected-target-helper", result.stderr)

    def test_normal_activation_can_introduce_generation_interface(self):
        command, _, target, marker = self.missing_preflight_rollback_fixture("normal")
        registry = target / "etc/abird-host-agent/generation-admission-registry.json"
        registry.parent.mkdir(parents=True)
        registry.write_text('{"schema_version":1,"domains":[]}\n')
        result = self.run_script(command)
        self.assertEqual(["rc:0"], result.stdout.splitlines())
        self.assertEqual("normal\n", marker.read_text())

    def test_rollback_does_not_use_target_generation_dispatcher(self):
        command, _, target, marker = self.missing_preflight_rollback_fixture()
        preflight = target / "sw/bin/abird-host-agent-generation-preflight"
        preflight.parent.mkdir(parents=True)
        preflight.write_text("#!/bin/sh\necho unexpected-target-helper >&2\nexit 0\n")
        preflight.chmod(0o700)
        result = self.run_script(command)
        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertFalse(marker.exists())
        self.assertNotIn("unexpected-target-helper", result.stderr)

    def test_normal_same_generation_cannot_bypass_broken_dispatcher(self):
        command, current, target, marker = self.missing_preflight_rollback_fixture("normal")
        switch = current / "bin/switch-to-configuration"
        switch.parent.mkdir(parents=True)
        shutil.copy2(target / "bin/switch-to-configuration", switch)
        registry = current / "etc/abird-host-agent/generation-admission-registry.json"
        registry.parent.mkdir(parents=True)
        registry.touch()
        command = command.replace(str(target), str(current))
        result = self.run_script(command)
        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertFalse(marker.exists())

    def test_activation_admission_mode_rejects_unknown_value(self):
        result = self.run_script(
            "init_vars\nnixbot_activation_command /nix/store/system switch 0 '' 0 unsafe",
            check=False,
        )
        self.assertEqual(2, result.returncode)
        self.assertEqual("", result.stdout)
        self.assertIn("unsupported activation admission mode", result.stderr)

    def test_nixbot_activation_runner_decodes_script_without_login_shell(self):
        fake_system = self.work_dir / "fake system"
        remote_bin = self.work_dir / "remote-bin"
        bash_path = shutil.which("bash")
        self.assertIsNotNone(bash_path)
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}"
            ln -s "$(command -v bash)" "{remote_bin}/bash"
            ln -s "$(command -v base64)" "{remote_bin}/base64"
            ln -s "$(command -v install)" "{remote_bin}/install"
            ln -s "$(command -v rm)" "{remote_bin}/rm"
            ln -s "$(command -v mv)" "{remote_bin}/mv"
            ln -s "$(command -v tee)" "{remote_bin}/tee"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            REMOTE_CURRENT_SYSTEM_PATH="{self.work_dir}/unmanaged-current-system"
            REMOTE_HOST_AGENT_CONFIG_DIR="{self.work_dir}/unmanaged-agent/config"
            REMOTE_HOST_AGENT_STATE_DIR="{self.work_dir}/unmanaged-agent/state"
            REMOTE_HOST_AGENT_RUNTIME_DIR="{self.work_dir}/unmanaged-agent/runtime"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{self.work_dir}/activation-results"
            mkdir -p "{fake_system}/bin"
            touch "{fake_system}/nixos-version"
            cat >"{fake_system}/bin/switch-to-configuration" <<'EOF_SWITCH'
#!{bash_path}
printf 'switched:%s\n' "$1"
EOF_SWITCH
            chmod +x "{fake_system}/bin/switch-to-configuration"
            script="$(nixbot_activation_command "{fake_system}" test 0 '')"
            runner="$(nixbot_activation_runner_command "$script" test-activation)"
            printf 'runner:%s\n' "$runner"
            eval "$runner"
            cat "{self.work_dir}/activation-results/test-activation.result"
            cat "{self.work_dir}/activation-results/test-activation.log"
            """
        )

        lines = result.stdout.splitlines()
        self.assertIn(f"{remote_bin}/bash -c", lines[0])
        self.assertIn(f"{remote_bin}/base64", lines[0])
        self.assertIn("--output-error=warn-nopipe", lines[0])
        self.assertIn("nixbot-activation", lines[0])
        self.assertNotIn(" -lc ", lines[0])
        self.assertNotIn("$'", lines[0])
        self.assertEqual("switched:test", lines[1])
        self.assertEqual("OutcomeSource=marker", lines[2])
        self.assertEqual("Result=success", lines[3])
        self.assertEqual("ExecMainStatus=0", lines[4])
        self.assertEqual("switched:test", lines[5])

    def test_nixbot_activation_runner_creates_absolute_result_directory(self):
        remote_bin = self.work_dir / "remote-bin"
        absolute_result_dir = self.work_dir / "nested" / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}"
            ln -s "$(command -v bash)" "{remote_bin}/bash"
            ln -s "$(command -v base64)" "{remote_bin}/base64"
            ln -s "$(command -v install)" "{remote_bin}/install"
            ln -s "$(command -v rm)" "{remote_bin}/rm"
            ln -s "$(command -v mv)" "{remote_bin}/mv"
            ln -s "$(command -v tee)" "{remote_bin}/tee"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{absolute_result_dir}"
            runner="$(nixbot_activation_runner_command 'printf absolute-path-ok' test-activation)"
            eval "$runner" >/dev/null
            [ -d "{absolute_result_dir}" ]
            cat "{absolute_result_dir}/test-activation.result"
            cat "{absolute_result_dir}/test-activation.log"
            """
        )

        self.assertEqual(
            [
                "OutcomeSource=marker",
                "Result=success",
                "ExecMainStatus=0",
                "absolute-path-ok",
            ],
            result.stdout.splitlines(),
        )

    def test_activation_runner_persists_an_in_progress_outcome_before_switch(self):
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            remote_bin={self.work_dir / "remote-bin"}
            mkdir -p "$remote_bin"
            for command in bash base64 install rm mv tee; do
              ln -s "$(command -v "$command")" "$remote_bin/$command"
            done
            REMOTE_SYSTEM_BIN_DIR="$remote_bin"
            REMOTE_SYSTEM_BASH="$remote_bin/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR={result_dir}
            runner="$(nixbot_activation_runner_command \
              'cat {result_dir}/test-activation.result' \
              test-activation)"
            eval "$runner" >/dev/null
            cat {result_dir}/test-activation.log
            printf '%s\n' final:
            cat {result_dir}/test-activation.result
            """
        )

        self.assertEqual(
            [
                "OutcomeSource=marker",
                "Result=running",
                "ExecMainStatus=255",
                "final:",
                "OutcomeSource=marker",
                "Result=success",
                "ExecMainStatus=0",
            ],
            result.stdout.splitlines(),
        )

    def test_activation_runner_defaults_to_persistent_remote_state(self):
        result = self.run_script(
            """
            init_vars
            nixbot_activation_runner_command ':' test-activation
            """
        )

        self.assertIn(
            "/var/lib/nixbot/activation-results/test-activation.result",
            result.stdout,
        )

    def test_activation_observer_replays_log_and_returns_marker_status(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            printf '%s\n' retained-activation-output \
              >"{result_dir}/test-activation.log"
            printf '%s\n' \
              OutcomeSource=marker \
              Result=exit-code \
              ExecMainStatus=37 \
              >"{result_dir}/test-activation.result"
            observer="$(nixbot_activation_observer_command test-activation)"
            set +e
            eval "$observer"
            observer_rc="$?"
            set -e
            printf 'observer-rc:%s\n' "$observer_rc"
            """
        )

        self.assertEqual(
            ["retained-activation-output", "observer-rc:37"],
            result.stdout.splitlines(),
        )

    def test_activation_observer_follows_running_unit_to_final_marker(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat sleep tail; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            printf '%s\n' \
              '#!{remote_bin}/bash' \
              'printf "%s\\n" "${{FAKE_MAIN_PID}}"' \
              >"{remote_bin}/systemctl"
            chmod +x "{remote_bin}/systemctl"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            printf '%s\n' first-line >"{result_dir}/test-activation.log"
            printf '%s\n' \
              OutcomeSource=marker \
              Result=running \
              ExecMainStatus=255 \
              >"{result_dir}/test-activation.result"
            (
              sleep 0.2
              printf '%s\n' final-line >>"{result_dir}/test-activation.log"
              printf '%s\n' \
                OutcomeSource=marker \
                Result=success \
                ExecMainStatus=0 \
                >"{result_dir}/test-activation.result"
            ) &
            FAKE_MAIN_PID="$!"
            export FAKE_MAIN_PID
            observer="$(nixbot_activation_observer_command test-activation)"
            eval "$observer"
            printf 'observer-rc:%s\n' "$?"
            """
        )

        self.assertEqual(
            ["first-line", "final-line", "observer-rc:0"],
            result.stdout.splitlines(),
        )

    def test_activation_observer_fails_when_unit_terminates_before_marker(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat sleep tail; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            cat >"{remote_bin}/systemctl" <<'EOF_SYSTEMCTL'
#!{remote_bin}/bash
case "$*" in
  *--property=Job*) : ;;
  *--property=LoadState*) printf '%s\n' loaded ;;
  *--property=ActiveState*) printf '%s\n' failed ;;
  *) printf '%s\n' 0 ;;
esac
EOF_SYSTEMCTL
            chmod +x "{remote_bin}/systemctl"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            observer="$(nixbot_activation_observer_command test-activation)"
            set +e
            eval "$observer"
            observer_rc="$?"
            set -e
            printf 'observer-rc:%s\n' "$observer_rc"
            """
        )

        self.assertEqual(["observer-rc:255"], result.stdout.splitlines())

    def test_activation_observer_fails_when_running_marker_never_gets_log(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat sleep tail; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            cat >"{remote_bin}/systemctl" <<'EOF_SYSTEMCTL'
#!{remote_bin}/bash
case "$*" in
  *--property=Job*) : ;;
  *--property=MainPID*) printf '%s\n' 0 ;;
  *--property=LoadState*) printf '%s\n' loaded ;;
  *--property=ActiveState*) printf '%s\n' failed ;;
esac
EOF_SYSTEMCTL
            chmod +x "{remote_bin}/systemctl"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            printf '%s\n' \
              OutcomeSource=marker \
              Result=running \
              ExecMainStatus=255 \
              >"{result_dir}/test-activation.result"
            observer="$(nixbot_activation_observer_command test-activation)"
            set +e
            eval "$observer"
            observer_rc="$?"
            set -e
            printf 'observer-rc:%s\n' "$observer_rc"
            """
        )

        self.assertEqual(["observer-rc:255"], result.stdout.splitlines())

    def test_activation_observer_waits_for_queued_inactive_unit(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        state_file = self.work_dir / "activation-observer-state"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat sleep tail; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            printf '%s\n' 0 >"{state_file}"
            cat >"{remote_bin}/systemctl" <<'EOF_SYSTEMCTL'
#!{remote_bin}/bash
state_file="$FAKE_STATE_FILE"
case "$*" in
  *--property=Job*)
    count="$(cat "$state_file")"
    count="$((count + 1))"
    printf '%s\n' "$count" >"$state_file"
    if [ "$count" -lt 3 ]; then
      printf '%s\n' /org/freedesktop/systemd1/job/1
    fi
    ;;
  *--property=LoadState*) printf '%s\n' loaded ;;
  *--property=ActiveState*) printf '%s\n' active ;;
  *--property=MainPID*) printf '%s\n' 0 ;;
esac
EOF_SYSTEMCTL
            chmod +x "{remote_bin}/systemctl"
            export FAKE_STATE_FILE="{state_file}"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            (
              sleep 0.4
              printf '%s\n' queued-unit-output \
                >"{result_dir}/test-activation.log"
              printf '%s\n' \
                OutcomeSource=marker \
                Result=success \
                ExecMainStatus=0 \
                >"{result_dir}/test-activation.result"
            ) &
            observer="$(nixbot_activation_observer_command test-activation)"
            eval "$observer"
            printf 'observer-rc:%s\n' "$?"
            """
        )

        self.assertEqual(
            ["queued-unit-output", "observer-rc:0"],
            result.stdout.splitlines(),
        )

    def test_activation_observer_fails_when_runtime_bound_expires(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            for command in bash base64 cat sleep tail; do
              ln -s "$(command -v "$command")" "{remote_bin}/$command"
            done
            cat >"{remote_bin}/systemctl" <<'EOF_SYSTEMCTL'
#!{remote_bin}/bash
case "$*" in
  *--property=Job*) : ;;
  *--property=LoadState*) printf '%s\n' loaded ;;
  *--property=ActiveState*) printf '%s\n' active ;;
esac
EOF_SYSTEMCTL
            chmod +x "{remote_bin}/systemctl"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            observer="$(nixbot_activation_observer_command test-activation)"
            # Replace the generated runtime-derived final argument so this unit
            # test exercises the same bound without waiting for production timeouts.
            observer="${{observer% *}} 2"
            set +e
            eval "$observer"
            observer_rc="$?"
            set -e
            printf 'observer-rc:%s\n' "$observer_rc"
            """
        )

        self.assertEqual(["observer-rc:255"], result.stdout.splitlines())

    def test_activation_observer_wrapper_propagates_decode_failure(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}" "{result_dir}"
            ln -s "$(command -v bash)" "{remote_bin}/bash"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            observer="$(nixbot_activation_observer_command test-activation)"
            set +e
            eval "$observer" 2>/dev/null
            observer_rc="$?"
            set -e
            printf 'observer-rc:%s\n' "$observer_rc"
            """
        )

        self.assertEqual(["observer-rc:127"], result.stdout.splitlines())

    def test_nixbot_activation_runner_survives_closed_output_reader(self):
        remote_bin = self.work_dir / "remote-bin"
        result_dir = self.work_dir / "activation-results"
        result = self.run_script(
            f"""
            init_vars
            mkdir -p "{remote_bin}"
            ln -s "$(command -v bash)" "{remote_bin}/bash"
            ln -s "$(command -v base64)" "{remote_bin}/base64"
            ln -s "$(command -v install)" "{remote_bin}/install"
            ln -s "$(command -v rm)" "{remote_bin}/rm"
            ln -s "$(command -v mv)" "{remote_bin}/mv"
            ln -s "$(command -v tee)" "{remote_bin}/tee"
            REMOTE_SYSTEM_BIN_DIR="{remote_bin}"
            REMOTE_SYSTEM_BASH="{remote_bin}/bash"
            NIXBOT_REMOTE_ACTIVATION_RESULT_DIR="{result_dir}"
            mkdir -p "{result_dir}"
            printf stale-marker >"{result_dir}/test-activation.result"
            printf stale-log >"{result_dir}/test-activation.log"
            script=$(cat <<'EOF_SCRIPT'
set -Eeuo pipefail
printf 'first-line\n'
sleep 0.1
printf 'observer-closed-line\n'
sleep 0.1
printf 'trailing-line\n'
exit 37
EOF_SCRIPT
            )
            runner="$(nixbot_activation_runner_command "$script" test-activation)"
            set +e
            eval "$runner" | head -n 1
            pipeline_status=("${{PIPESTATUS[@]}}")
            runner_rc="${{pipeline_status[0]}}"
            set -e
            printf 'runner-rc:%s\n' "$runner_rc"
            cat "{result_dir}/test-activation.result"
            printf '%s\n' log:
            cat "{result_dir}/test-activation.log"
            """
        )

        self.assertEqual(
            [
                "first-line",
                "runner-rc:37",
                "OutcomeSource=marker",
                "Result=exit-code",
                "ExecMainStatus=37",
                "log:",
                "first-line",
                "observer-closed-line",
                "trailing-line",
            ],
            result.stdout.splitlines(),
        )

    def test_host_boot_is_container_evaluates_boolean_as_json(self):
        result = self.run_script(
            """
            init_vars
            run_supervised_stdout_capture() {
              local -n out_ref="$1"
              shift 2
              printf 'args:%s\n' "$*"
              case " $* " in
                *" --json "*) ;;
                *) echo "missing --json" >&2; return 2 ;;
              esac
              case " $* " in
                *" --raw "*) echo "unexpected --raw" >&2; return 2 ;;
              esac
              out_ref="${BOOT_IS_CONTAINER}"
              return 0
            }

            set +e
            BOOT_IS_CONTAINER=false
            host_boot_is_container pvl-l5
            printf 'false-rc:%s\n' "$?"
            BOOT_IS_CONTAINER=true
            host_boot_is_container pvl-lxc
            printf 'true-rc:%s\n' "$?"
            set -e
            """
        )

        lines = result.stdout.splitlines()
        self.assertIn("--json", lines[0])
        self.assertIn("--option warn-dirty false", lines[0])
        self.assertNotIn("--raw", lines[0])
        self.assertEqual("false-rc:1", lines[1])
        self.assertIn("--json", lines[2])
        self.assertIn("--option warn-dirty false", lines[2])
        self.assertNotIn("--raw", lines[2])
        self.assertEqual("true-rc:0", lines[3])

    def test_activation_post_promote_bootloader_goal_is_contained(self):
        result = self.run_script(
            """
            init_vars
            host_boot_is_container() {
              case "$1" in
                physical) return 1 ;;
                container) return 0 ;;
                *) echo "unexpected container eval" >&2; return 2 ;;
              esac
            }
            printf 'physical:%s\n' "$(activation_post_promote_bootloader_goal physical switch)"
            printf 'container:%s\n' "$(activation_post_promote_bootloader_goal container switch)"
            printf 'test:%s\n' "$(activation_post_promote_bootloader_goal unexpected test)"
            """
        )

        self.assertEqual(
            ["physical:boot", "container:", "test:"],
            result.stdout.splitlines(),
        )
        self.assertNotIn("unexpected container eval", result.stderr)

    def test_read_snapshot_system_path_file_extracts_single_system_path(self):
        snapshot_file = self.work_dir / "snapshot.path"
        result = self.run_script(
            f"""
            init_vars
            printf '%s\n%s\n' \
              "warning: Git tree '/tmp/repo' is dirty" \
              "/nix/store/h6ai32lqbrwmlkn8qv79cq0xbns8s801-nixos-system-pvl-l5-26.05" \
              >{snapshot_file}
            read_snapshot_system_path_file {snapshot_file}

            printf '%s\n%s\n' \
              "/nix/store/h6ai32lqbrwmlkn8qv79cq0xbns8s801-nixos-system-pvl-l5-26.05" \
              "/nix/store/215y4cfg0phxmd9m0bdiz6wa5zpqyac5-nixos-system-pvl-x2-26.05" \
              >{snapshot_file}
            set +e
            read_snapshot_system_path_file {snapshot_file}
            printf 'multi-rc:%s\n' "$?"
            set -e
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual(
            "/nix/store/h6ai32lqbrwmlkn8qv79cq0xbns8s801-nixos-system-pvl-l5-26.05",
            lines[0],
        )
        self.assertEqual("multi-rc:1", lines[1])

    def test_parent_readiness_fast_success_summarizes_per_parent(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_PARENT_READINESS_SLOW_SECS=10
            host_parent_for() { printf 'parent'; }
            host_parent_resource_for() { printf '%s' "${1#abird-}"; }
            host_parent_reconcile_template_for() { printf 'reconcile{resourceArgs}'; }
            host_parent_settle_template_for() { printf 'settle{resourceArgs}'; }
            prepare_deploy_context() { return 0; }
            retry_transport_command() { return 0; }
            ensure_deploy_wave_parent_readiness abird-ci abird-corp
            """
        )

        self.assertIn("--- Parent Readiness: parent ---", result.stderr)
        self.assertIn("[parent-readiness] parent: ok (0s)", result.stderr)
        self.assertNotIn("starting reconcile", result.stderr)
        self.assertNotIn("reconcile ok for", result.stderr)
        self.assertNotIn("ci, corp", result.stderr)

    def test_parent_readiness_slow_success_expands_phase_detail(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_PARENT_READINESS_SLOW_SECS=0
            retry_transport_command() { return 0; }
            run_named_prepared_root_command reconcile parent "ci, corp" true
            """
        )

        self.assertRegex(result.stderr, r"\[parent-readiness\] parent: reconcile ok for ci, corp after [0-9]+s")

    def test_parent_readiness_failure_keeps_phase_and_resources(self):
        result = self.run_script(
            """
            init_vars
            retry_transport_command() { return 7; }
            set +e
            run_named_prepared_root_command settle parent "ci, corp" false
            printf 'rc:%s\n' "$?"
            set -e
            """
        )

        self.assertEqual(["rc:7"], result.stdout.splitlines())
        self.assertRegex(result.stderr, r"\[parent-readiness\] parent: settle failed for ci, corp after [0-9]+s")

    def test_build_plan_cache_miss_progress_is_concise(self):
        result = self.run_script(
            """
            init_vars
            read_cached_host_build_plan() { return 1; }
            eval_host_build_plan_drv_path() { printf '/nix/store/app.drv\\n'; }
            write_cached_host_build_plan() { return 0; }
            resolve_host_build_plan_drv_path app
            """
        )

        self.assertEqual(["/nix/store/app.drv"], result.stdout.splitlines())
        self.assertIn("Run: nix eval", result.stderr)
        self.assertNotIn("Evaluating..", result.stderr)
        self.assertNotIn("Evaluating build plan for app", result.stderr)

    def test_activate_prepared_system_path_uses_transient_unit_command_shape(self):
        cmd_file = self.work_dir / "activate-cmd"
        result = self.run_script(
            f"""
            init_vars
            GOAL=boot
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 1; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref=''
              return 0
            }}
            activate_prepared_system_path app '/nix/store/system path'
            printf 'activate-rc:%s\n' "$?"
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("activate-rc:0", lines[0])
        command = lines[1]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)
        self.assertIn("-E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER -E NIXOS_NO_CHECK", command)
        self.assertIn("--expand-environment=no", command)
        self.assertIn("--property=RuntimeMaxSec=", command)
        self.assertIn("--property=TimeoutStopSec=", command)
        self.assertIn("--property=KillMode=control-group", command)
        self.assertIn("--property=CollectMode=inactive-or-failed", command)
        self.assertIn("--collect --no-block --no-ask-password --quiet", command)
        self.assertNotIn(" --wait ", command)
        self.assertNotIn(" --pipe ", command)
        self.assertLess(command.index(" --no-block "), command.index("nixbot-activation-observer"))
        self.assertRegex(command, r"--unit=nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}")
        self.assertIn("/run/current-system/sw/bin/bash -c", command)
        self.assertIn("/run/current-system/sw/bin/base64", command)
        self.assertIn("/run/current-system/sw/bin/tee", command)
        self.assertIn("--output-error=warn-nopipe", command)
        self.assertIn("nixbot-activation", command)
        self.assertIn("nixbot-activation-observer", command)
        self.assertNotIn(" -lc ", command)
        self.assertNotIn("$'", command)

    def test_parallel_switch_activation_uses_wait_guard_and_shared_lock(self):
        cmd_file = self.work_dir / "parallel-switch-cmd"
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ printf 'nixbot-wait:%s:%s:%s\\n' "$1" "$2" "$3"; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref=''
              return 0
            }}
            activate_prepared_system_path app '/nix/store/system path'
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertRegex(
            lines[0],
            r"^nixbot-wait:app:nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}\.service:deploy$",
        )
        command = lines[1]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)

    def test_activate_prepared_system_path_retries_when_transport_drops_before_switch(self):
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=2
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=1
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            report_activation_lock_contention_if_present() {{ :; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            sleep_for_retry_or_signal() {{
              printf 'sleep:%s\\n' "$1"
              return 0
            }}
            attempts=0
            run_activation_with_progress() {{
              local -n out_ref="$1"
              attempts=$((attempts + 1))
              printf 'activation:%s:%s:%s:%s\\n' "$attempts" "$2" "$3" "$4"
              if [ "$attempts" -eq 1 ]; then
                out_ref='Connection timed out during banner exchange'
                return 255
              fi
              out_ref=''
              return 0
            }}
            verify_deploy_target_state_after_transport_loss() {{ printf 'unexpected-verify\\n'; }}
            activate_prepared_system_path app '/nix/store/system path'
            printf 'rc:%s attempts:%s\\n' "$?" "$attempts"
            """
        )

        lines = result.stdout.splitlines()
        self.assertRegex(
            lines[0],
            r"^activation:1:app:deploy:nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}$",
        )
        self.assertEqual("sleep:1", lines[1])
        self.assertRegex(
            lines[2],
            r"^activation:2:app:deploy:nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}-retry2$",
        )
        self.assertNotEqual(lines[0].replace("activation:1:", ""), lines[2].replace("activation:2:", ""))
        self.assertEqual("rc:0 attempts:2", lines[3])
        self.assertNotIn("unexpected-verify", result.stdout)
        self.assertIn(
            "Deploy SSH connection for app failed before activation admission; retrying (2/2) in 1s",
            result.stderr,
        )

    def test_activate_prepared_system_path_ambiguous_transport_loss_does_not_retry(self):
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=2
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            report_activation_lock_contention_if_present() {{ :; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            attempts=0
            run_activation_with_progress() {{
              local -n out_ref="$1"
              attempts=$((attempts + 1))
              out_ref='client_loop: send disconnect: Broken pipe'
              return 255
            }}
            verify_deploy_target_state_after_transport_loss() {{
              printf 'verified-inconclusive\\n'
              return 1
            }}
            sleep_for_retry_or_signal() {{ printf 'unexpected-sleep\\n'; }}
            set +e
            activate_prepared_system_path app /nix/store/system
            printf 'rc:%s attempts:%s\\n' "$?" "$attempts"
            """
        )

        self.assertEqual(
            ["verified-inconclusive", "rc:255 attempts:1"],
            result.stdout.splitlines(),
        )
        self.assertNotIn("unexpected-sleep", result.stdout)

    def test_activate_prepared_system_path_records_pre_switch_rejection(self):
        for output, status in (
            ("Pre-switch checks failed", 1),
            ("[generation-admission] rejected-before-switch", 23),
            ("[generation-admission] rejected-before-switch", 255),
        ):
            with self.subTest(output=output, status=status):
                self.assert_pre_switch_rejection(output, status)

    def assert_pre_switch_rejection(self, output, status):
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            report_activation_lock_contention_if_present() {{ printf 'unexpected-lock-report\n'; }}
            verify_deploy_target_state_after_transport_loss() {{ printf 'unexpected-transport-verify\n'; }}
            run_activation_with_progress() {{
              local -n out_ref="$1"
              out_ref='{output}'
              return {status}
            }}
            set +e
            activate_prepared_system_path app /nix/store/system
            printf 'rc:%s\n' "$?"
            set -e
            printf 'marker:%s\n' "$(cat "$(deploy_pre_switch_rejection_marker_file app)")"
            """
        )

        self.assertEqual([f"rc:{status}", "marker:app"], result.stdout.splitlines())
        self.assertNotIn("unexpected", result.stdout)
        self.assertIn(
            "Deploy activation for app was rejected before switching; current generation unchanged",
            result.stderr,
        )

    def test_activate_prepared_system_path_signal_does_not_recover_as_transport_loss(self):
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            report_activation_lock_contention_if_present() {{
              printf 'report:%s:%s\\n' "$1" "$2"
            }}
            verify_deploy_target_state_after_transport_loss() {{
              printf 'verify:%s:%s\\n' "$1" "$2"
              return 0
            }}
            run_activation_with_progress() {{
              local -n out_ref="$1"
              printf 'activation:%s:%s:%s\\n' "$2" "$3" "$4"
              out_ref='Connection timed out during banner exchange'
              return 143
            }}
            set +e
            activate_prepared_system_path app '/nix/store/system path'
            printf 'rc:%s\\n' "$?"
            """
        )

        lines = result.stdout.splitlines()
        self.assertRegex(
            lines[0],
            r"^activation:app:deploy:nixbot-switch-to-configuration-test\.id-[0-9a-f]{16}$",
        )
        self.assertEqual("rc:143", lines[1])
        self.assertNotIn("verify:", result.stdout)
        self.assertNotIn("report:", result.stdout)
        self.assertNotIn("Deploy transport closed or failed for app", result.stderr)

    def test_activation_verification_sample_reads_outcome_before_generation_once(self):
        cmd_file = self.work_dir / "activation-verification-sample-cmd"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_REMOTE_READ_TIMEOUT_SECS=17
            run_prepared_root_command_without_control_master_with_timeout() {{
              printf '%s' "$2" >{cmd_file}
              printf 'bounded-call:%s\\n' "$1"
            }}
            read_remote_activation_verification_sample unit.service
            printf '\\n'
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("bounded-call:17", lines[0])
        command = lines[-1]
        self.assertLess(command.index("systemctl show"), command.index('printf "CurrentSystemPath="'))
        self.assertLess(command.index('printf "CurrentSystemPath="'), command.index("readlink -f"))

    def test_deploy_transport_verification_waits_for_activation_unit_to_settle(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            tick=0
            state_file="${TMPDIR:-/tmp}/nixbot-deploy-state-calls.$$"
            printf '0\\n' > "$state_file"
            date() {
              if [ "${1:-}" = "+%s" ]; then
                printf '%s\\n' "$tick"
              else
                command date "$@"
              fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              state_calls="$(cat "$state_file")"
              state_calls=$((state_calls + 1))
              printf '%s\\n' "$state_calls" > "$state_file"
              if [ "$state_calls" -eq 1 ]; then
                printf '%s\\n' \
                  'LoadState=loaded' \
                  'ActiveState=active' \
                  'CurrentSystemPath=/nix/store/system-nixos-system-app'
              else
                printf '%s\\n' \
                  'ActiveState=inactive' \
                  'OutcomeSource=marker' \
                  'Result=success' \
                  'ExecMainStatus=0' \
                  'CurrentSystemPath=/nix/store/system-nixos-system-app'
              fi
            }
            sleep_for_retry_or_signal() {
              printf 'sleep:%s\\n' "$1"
              tick=$((tick + 5))
              return 0
            }
            verify_deploy_target_state_after_transport_loss app '/nix/store/system-nixos-system-app' unit.service 0
            state_calls="$(cat "$state_file")"
            printf 'rc:%s state-calls:%s\\n' "$?" "$state_calls"
            """
        )

        self.assertEqual(["sleep:5", "rc:0 state-calls:2"], result.stdout.splitlines())
        self.assertIn(
            "Deploy transport closed for app; waiting for activation result (elapsed=0s state=active)",
            result.stderr,
        )

    def test_deploy_transport_verification_rejects_authoritative_settle_before_switch(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            date() {
              if [ "${1:-}" = "+%s" ]; then
                printf '%s\\n' 0
              else
                command date "$@"
              fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              printf '%s\\n' \
                'LoadState=loaded' \
                'ActiveState=inactive' \
                'Result=success' \
                'ExecMainStatus=0' \
                'CurrentSystemPath=/nix/store/old-nixos-system-app'
            }
            set +e
            verify_deploy_target_state_after_transport_loss app '/nix/store/system-nixos-system-app' unit.service 0
            printf 'rc:%s\\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn(
            "Deploy activation for app settled as inactive without switching to /nix/store/system-nixos-system-app",
            result.stderr,
        )

    def test_deploy_transport_verification_waits_through_unknown_state(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            tick=0
            calls_file="${TMPDIR:-/tmp}/nixbot-deploy-unknown-calls.$$"
            printf '0\\n' > "$calls_file"
            date() {
              if [ "${1:-}" = "+%s" ]; then
                printf '%s\\n' "$tick"
              else
                command date "$@"
              fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              calls="$(cat "$calls_file")"
              calls=$((calls + 1))
              printf '%s\\n' "$calls" > "$calls_file"
              if [ "$calls" -eq 1 ]; then
                printf '%s\\n' \
                  'LoadState=not-found' \
                  'ActiveState=inactive' \
                  'Result=success' \
                  'ExecMainStatus=0' \
                  'CurrentSystemPath=/nix/store/old-nixos-system-app'
              else
                printf '%s\\n' \
                  'ActiveState=inactive' \
                  'OutcomeSource=marker' \
                  'Result=success' \
                  'ExecMainStatus=0' \
                  'CurrentSystemPath=/nix/store/system-nixos-system-app'
              fi
            }
            sleep_for_retry_or_signal() {
              printf 'sleep:%s\\n' "$1"
              tick=$((tick + 5))
              return 0
            }
            verify_deploy_target_state_after_transport_loss app '/nix/store/system-nixos-system-app' unit.service 0
            calls="$(cat "$calls_file")"
            printf 'rc:%s calls:%s\\n' "$?" "$calls"
            """
        )

        self.assertEqual(["sleep:5", "rc:0 calls:2"], result.stdout.splitlines())
        self.assertIn(
            "Deploy transport closed for app; waiting for activation result (elapsed=0s state=unknown)",
            result.stderr,
        )

    def test_rollback_transport_verification_waits_for_activation_unit_to_settle(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            tick=0
            state_file="${TMPDIR:-/tmp}/nixbot-rollback-state-calls.$$"
            printf '0\\n' > "$state_file"
            date() {
              if [ "${1:-}" = "+%s" ]; then
                printf '%s\\n' "$tick"
              else
                command date "$@"
              fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              state_calls="$(cat "$state_file")"
              state_calls=$((state_calls + 1))
              printf '%s\\n' "$state_calls" > "$state_file"
              if [ "$state_calls" -eq 1 ]; then
                printf '%s\\n' \
                  'LoadState=loaded' \
                  'ActiveState=active' \
                  'CurrentSystemPath=/nix/store/snapshot-nixos-system-app'
              else
                printf '%s\\n' \
                  'ActiveState=inactive' \
                  'OutcomeSource=marker' \
                  'Result=success' \
                  'ExecMainStatus=0' \
                  'CurrentSystemPath=/nix/store/snapshot-nixos-system-app'
              fi
            }
            sleep_for_retry_or_signal() {
              printf 'sleep:%s\\n' "$1"
              tick=$((tick + 5))
              return 0
            }
            verify_rollback_target_state app '/nix/store/snapshot-nixos-system-app' unit.service 0
            state_calls="$(cat "$state_file")"
            printf 'rc:%s state-calls:%s\\n' "$?" "$state_calls"
            """
        )

        self.assertEqual(["sleep:5", "rc:0 state-calls:2"], result.stdout.splitlines())
        self.assertIn(
            "Rollback transport closed for app; waiting for activation result (elapsed=0s state=active)",
            result.stderr,
        )

    def test_deploy_transport_verification_rejects_failed_activation_after_switch(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            date() {
              if [ "${1:-}" = "+%s" ]; then printf '0\\n'; else command date "$@"; fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              printf '%s\\n' \
                'ActiveState=inactive' \
                'OutcomeSource=marker' \
                'Result=exit-code' \
                'ExecMainStatus=101' \
                  'CurrentSystemPath=/nix/store/system-nixos-system-app'
            }
            read_remote_activation_log_tail() {
              printf '%s\n' 'retained-before-disconnect' 'retained-failure-detail'
            }
            set +e
            verify_deploy_target_state_after_transport_loss app '/nix/store/system-nixos-system-app' unit.service 0
            printf 'rc:%s\\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("Deploy activation for app failed after switching", result.stderr)
        self.assertIn("Result=exit-code", result.stderr)
        self.assertIn("ExecMainStatus=101", result.stderr)
        self.assertIn("Retained deploy activation log tail for app", result.stderr)
        self.assertIn("retained-before-disconnect", result.stderr)
        self.assertIn("retained-failure-detail", result.stderr)

    def test_deploy_transport_verification_rejects_interrupted_persistent_activation(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=120
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=30
            date() { printf '0\n'; }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              printf '%s\n' \
                'OutcomeSource=marker' \
                'Result=running' \
                'ExecMainStatus=255' \
                'LoadState=not-found' \
                'ActiveState=inactive' \
                'CurrentSystemPath=/nix/store/system-nixos-system-app'
            }
            set +e
            verify_deploy_target_state_after_transport_loss \
              app /nix/store/system-nixos-system-app unit.service 0
            printf 'rc:%s\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("failed after switching", result.stderr)
        self.assertIn("Result=running", result.stderr)

    def test_deploy_transport_verification_missing_unit_old_generation_is_inconclusive(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_REMOTE_ACTIVATION_RUNTIME_MAX_SECS=1
            NIXBOT_REMOTE_ACTIVATION_STOP_TIMEOUT_SECS=1
            tick=0
            date() {
              if [ "${1:-}" = "+%s" ]; then printf '%s\\n' "$tick"; else command date "$@"; fi
            }
            prepare_deploy_context() { return 0; }
            read_remote_activation_verification_sample() {
              printf '%s\\n' \
                'LoadState=not-found' \
                'ActiveState=inactive' \
                'Result=success' \
                'ExecMainStatus=0' \
                'CurrentSystemPath=/nix/store/old-nixos-system-app'
            }
            sleep_for_retry_or_signal() {
              printf 'sleep:%s\\n' "$1"
              tick=$((tick + 5))
            }
            set +e
            verify_deploy_target_state_after_transport_loss app '/nix/store/system-nixos-system-app' unit.service 0
            printf 'rc:%s\\n' "$?"
            """
        )

        self.assertEqual(["sleep:5", "rc:1"], result.stdout.splitlines())
        self.assertIn("Deploy transport verification for app timed out", result.stderr)
        self.assertNotIn("settled as inactive", result.stderr)
        self.assertNotIn("failed after switching", result.stderr)

    def test_run_activation_with_progress_preserves_output_and_stops_heartbeat(self):
        result = self.run_script(
            """
            init_vars
            start_activation_progress_heartbeat() {
              local -n pid_out="$1"
              pid_out='heartbeat-pid'
            }
            stop_activation_progress_heartbeat() {
              printf 'stopped:%s\\n' "$1"
            }
            run_with_combined_stream_capture() {
              local -n out_ref="$1"
              shift
              printf 'capture-command:%s:%s\\n' "$1" "$2"
              out_ref='activation output'
              return "$CAPTURE_RC"
            }
            CAPTURE_RC=0
            run_activation_with_progress output app deploy unit.service 123 'activate command'
            printf 'success-rc:%s output:%s\\n' "$?" "$output"
            set +e
            CAPTURE_RC=42
            run_activation_with_progress output app deploy unit.service 123 'activate command'
            printf 'failure-rc:%s output:%s\\n' "$?" "$output"
            set -e
            """
        )

        self.assertEqual(
            [
                "capture-command:run_prepared_root_command_without_control_master:activate command",
                "stopped:heartbeat-pid",
                "success-rc:0 output:activation output",
                "capture-command:run_prepared_root_command_without_control_master:activate command",
                "stopped:heartbeat-pid",
                "failure-rc:42 output:activation output",
            ],
            result.stdout.splitlines(),
        )

    def test_activation_progress_probe_reports_managed_user_units(self):
        result = self.run_script(
            """
            init_vars
            command="$(activation_progress_probe_script app unit.service 123)"
            bash -n <<<"$command"
            printf '%s' "$command"
            """
        )

        self.assertIn("_remote_activation_progress_probe app unit.service 123", result.stdout)
        self.assertIn("/etc/systemd/user/*-managed.target", result.stdout)
        self.assertIn("_remote_managed_user_names", result.stdout)
        self.assertIn("pending user units for %s", result.stdout)
        self.assertIn(
            "systemctl --user list-units --type=service,target --state=activating,deactivating,reloading",
            result.stdout,
        )
        self.assertIn("systemctl --user list-jobs --no-legend --plain", result.stdout)
        self.assertIn("active user jobs for %s", result.stdout)
        self.assertIn("_remote_activation_filter_user_units", result.stdout)

    def test_activation_progress_filter_removes_transient_podman_healthchecks(self):
        result = self.run_script(
            """
            init_vars
            printf '%s\n' \
              'abird-stalwart.service loaded failed failed podman: abird: stalwart' \
              'abc.service loaded failed failed [systemd-run] podman healthcheck run abc' \
              'def.service loaded failed failed /nix/store/podman/bin/.podman-wrapped healthcheck run def' |
              _remote_activation_filter_user_units
            """
        )

        self.assertEqual(
            ["abird-stalwart.service loaded failed failed podman: abird: stalwart"],
            result.stdout.splitlines(),
        )

    def test_activate_prepared_system_path_disables_bootloader_for_containers(self):
        cmd_file = self.work_dir / "activate-container-cmd"
        result = self.run_script(
            f"""
            init_vars
            GOAL=switch
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            host_boot_is_container() {{ return 0; }}
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref=''
              return 0
            }}
            activate_prepared_system_path app '/nix/store/system path'
            printf 'activate-rc:%s\n' "$?"
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("activate-rc:0", lines[0])
        command = lines[1]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)
        self.assertIn("/run/current-system/sw/bin/bash -c", command)
        self.assertIn("/run/current-system/sw/bin/base64", command)
        self.assertIn("/run/current-system/sw/bin/tee", command)
        self.assertIn("--output-error=warn-nopipe", command)
        self.assertIn("nixbot-activation", command)
        self.assertNotIn(" -lc ", command)
        self.assertNotIn("$'", command)

    def test_activate_prepared_system_path_does_not_persist_test_goal(self):
        cmd_file = self.work_dir / "activate-test-cmd"
        result = self.run_script(
            f"""
            init_vars
            GOAL=test
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            wait_for_in_flight_nixbot_activation() {{ return 0; }}
            host_boot_is_container() {{
              echo "unexpected container eval" >&2
              return 2
            }}
            run_with_combined_stream_capture() {{
              local -n out_ref="$1"
              shift
              printf '%s\n' "$2" >{cmd_file}
              out_ref=''
              return 0
            }}
            activate_prepared_system_path app '/nix/store/system path'
            printf 'activate-rc:%s\n' "$?"
            cat {cmd_file}
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("activate-rc:0", lines[0])
        command = lines[1]
        self.assertIn("env NIXOS_INSTALL_BOOTLOADER=0 systemd-run", command)
        self.assert_activation_lock_is_supervised(command)
        self.assertIn("/run/current-system/sw/bin/bash -c", command)
        self.assertIn("/run/current-system/sw/bin/base64", command)
        self.assertIn("/run/current-system/sw/bin/tee", command)
        self.assertIn("--output-error=warn-nopipe", command)
        self.assertIn("nixbot-activation", command)
        self.assertNotIn(" -lc ", command)
        self.assertNotIn("$'", command)
        self.assertNotIn("unexpected container eval", result.stderr)

    def test_build_cache_mode_resolution_uses_configured_cache_identity(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            BUILD_CACHE_HOST=cache-owner
            BUILD_HOST_DEPLOY_MODE=auto
            resolved_target_host_for_role() {
              case "$1" in
                builder|cache-owner) printf '10.0.0.5\n' ;;
                other) printf '10.0.0.6\n' ;;
                *) return 1 ;;
              esac
            }
            effective_build_host_deploy_mode
            BUILD_HOST=other
            effective_build_host_deploy_mode
            BUILD_HOST_DEPLOY_MODE=cache
            effective_build_host_deploy_mode
            BUILD_HOST_DEPLOY_MODE=local-copy
            effective_build_host_deploy_mode
            """
        )

        self.assertEqual(
            ["cache", "local-copy", "cache", "local-copy"],
            result.stdout.splitlines(),
        )

    def test_remote_build_only_copyback_uses_authenticated_builder_store(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            BUILD_CACHE_HOST=builder
            BUILD_CACHE_URL=http://cache:5000
            target_trusted_public_keys_for_copy() {
              printf 'unexpected cache trust lookup\n'
              return 1
            }
            run_remote_store_command_with_retry() {
              printf 'sshopts=%s\n' "$3"
              printf 'recovery=%s:%s\n' "$4" "$5"
              printf 'command:'
              printf '<%s>' "${@:7}"
              printf '\n'
            }
            nix() {
              printf 'verify:'
              printf '<%s>' "$@"
              printf '\n'
            }
            copy_remote_build_closure_to_local_store \
              target \
              ssh-ng://nixbot@builder \
              '-o ProxyJump=gateway' \
              /nix/store/system
            """
        )

        self.assertEqual(
            [
                "sshopts=-o ProxyJump=gateway",
                "recovery=target:/nix/store/system",
                "command:<nix><copy><--from><ssh-ng://nixbot@builder><"
                "/nix/store/system>",
            ],
            result.stdout.splitlines(),
        )
        self.assertNotIn("cache", result.stdout)
        self.assertIn(
            "Copying built closure from builder to local store: /nix/store/system",
            result.stderr,
        )
        self.assertIn(
            "verify:<path-info><--closure-size><--human-readable>"
            "</nix/store/system>",
            result.stderr,
        )

    def test_build_host_store_identity_uses_canonical_resource(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            NIXBOT_HOSTS_JSON='{
              "builder-endpoint": {
                "resourceId": "builder",
                "target": "10.0.0.5"
              },
              "other-store": {
                "resourceId": "other",
                "target": "10.0.0.5"
              },
              "plain": {"target": "10.0.0.6"}
            }'
            for node in builder builder-endpoint other-store plain; do
              if build_host_shares_store_with_node "$node"; then
                printf '%s=same\n' "$node"
              else
                printf '%s=different\n' "$node"
              fi
            done
            """
        )

        self.assertEqual(
            [
                "builder=same",
                "builder-endpoint=same",
                "other-store=different",
                "plain=different",
            ],
            result.stdout.splitlines(),
        )

    def test_same_store_closure_validation_is_offline_and_recursive(self):
        result = self.run_script(
            """
            init_vars
            run_prepared_root_command_with_retry() {
              printf 'label=%s\ncommand=%s\n' "$1" "$2"
            }
            validate_build_host_closure_on_prepared_target pvl-x2 /nix/store/system
            """
        )

        self.assertEqual(
            [
                "label=Build-host closure validation on pvl-x2",
                "command=nix --offline --quiet store verify --no-contents --no-trust --recursive /nix/store/system",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "Validating built closure already present on pvl-x2 build-host store",
            result.stderr,
        )

    def test_remote_build_uses_guarded_no_link_realization(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            ACTION=deploy
            test_root="$(dirname "$NIXBOT_HOST_AGENT")"
            events="$test_root/events"
            log_host_stage() { :; }
            wait_for_build_host_lease() {
              [ -z "${1:-}" ] || printf -v "$1" 1
              printf 'lease\n' >>"$events"
            }
            resolve_host_build_drv_path() { printf '/nix/store/test.drv\n'; }
            prepare_build_host_store_context() {
              local -n store_ref="$2" ssh_opts_ref="$3"
              store_ref=ssh-ng://builder
              ssh_opts_ref=''
            }
            copy_build_drv_to_remote_store() { printf 'copy\n' >>"$events"; }
            run_build_host_command_with_retry() {
              local -n output_ref="$1"
              printf 'command:%s\n' "$3" >>"$events"
              output_ref=/nix/store/test-system
            }
            is_deploy_style_action() { return 0; }
            require_remote_build_cache_for_deploy() { printf 'cache\n' >>"$events"; }

            remote_build_host abird-corp
            cat "$events"
            """
        )

        self.assertEqual("/nix/store/test-system", result.stdout.splitlines()[0])
        events = result.stdout.splitlines()[1:]
        self.assertEqual("lease", events[0])
        self.assertEqual("copy", events[1])
        self.assertIn("/run/current-system/sw/bin/bash -c", events[2])
        self.assertIn("/run/current-system/sw/bin/flock", events[2])
        self.assertIn("/nix/var/nix", events[2])
        self.assertIn(" nix build ", events[2])
        self.assertNotIn("abird-nix-build-lease", events[2])
        self.assertIn("--print-out-paths --no-link --fallback", events[2])
        self.assertNotIn(" -o ", events[2])
        self.assertEqual(["lease", "cache"], events[3:])

    def test_build_job_interrupt_reaches_supervised_remote_build(self):
        marker = self.work_dir / "build-started"
        status = self.work_dir / "build.status"
        output = self.work_dir / "build.path"
        runtime = self.work_dir / "runtime"
        diagnostics = self.work_dir / "diagnostics"
        body = textwrap.dedent(
            f"""
            set -Eeuo pipefail
            source {self.test_script}
            init_vars
            RUNTIME_WORK_ROOT={runtime}
            RUNTIME_WORK_FALLBACK_ROOT={runtime}-fallback
            RUNTIME_WORK_DIR={runtime}/run-test
            NIXBOT_DIAG_DIR={diagnostics}/diag-test
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            FORCE_PREFIX_HOST_LOGS=0
            trap : INT
            resolve_build_out_path() {{
              local captured=""
              run_supervised_stdout_capture captured "" \
                bash -c 'trap "" INT; : >"$1"; sleep 30' _ {marker}
            }}
            set +e
            run_build_job app {output} {status}
            rc="$?"
            set -e
            exit "$rc"
            """
        )
        env = os.environ.copy()
        env["NIXBOT_HOST_AGENT"] = str(self.work_dir / "missing-host-agent")
        env.pop("GITHUB_TOKEN", None)
        env.pop("GH_TOKEN", None)
        process = subprocess.Popen(
            ["bash", "-c", body],
            cwd=self.repo_root,
            env=env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            start_new_session=True,
        )
        deadline = time.monotonic() + 10
        while not marker.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue(marker.exists(), "build worker did not start")
        os.killpg(process.pid, signal.SIGINT)
        try:
            stdout, stderr = process.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            stdout, stderr = process.communicate()
            self.fail(f"interrupted build worker remained alive: {stdout=} {stderr=}")
        self.assertEqual(130, process.returncode, stderr)

    def test_remote_build_recovery_rejects_changed_output_path(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            resolve_host_build_drv_path() { printf '/nix/store/test.drv\n'; }
            prepare_build_host_store_context() {
              local -n store_ref="$2" ssh_opts_ref="$3"
              store_ref=ssh-ng://builder
              ssh_opts_ref=''
            }
            copy_build_drv_to_remote_store() { :; }
            run_build_host_command_with_retry() {
              local -n output_ref="$1"
              output_ref=/nix/store/unexpected-system
            }
            set +e
            realize_remote_build_output_guarded out abird-corp /nix/store/expected-system
            printf 'rc:%s\n' "$?"
            set -e
            """,
        )

        self.assertEqual("rc:1", result.stdout.strip())
        self.assertIn("expected /nix/store/expected-system", result.stderr)

    def test_lease_epoch_change_revalidates_only_current_output(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            epochs=(1 2 2 2)
            epoch_index=0
            wait_for_build_host_lease() {
              printf -v "$1" '%s' "${epochs[$epoch_index]}"
              epoch_index=$((epoch_index + 1))
            }
            realize_remote_build_output_guarded() {
              local -n output_ref="$1"
              printf 'realize:%s:%s\n' "$2" "${3:-new}"
              output_ref="${3:-/nix/store/test-system}"
            }

            realize_remote_build_output_available out abird-corp
            printf 'out:%s\n' "$out"
            """
        )

        self.assertEqual(
            [
                "realize:abird-corp:new",
                "realize:abird-corp:/nix/store/test-system",
                "out:/nix/store/test-system",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "Remote build lease changed; revalidating abird-corp",
            result.stderr,
        )

    def test_build_lease_heartbeat_is_independent_of_progress_interval(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_BUILD_HEARTBEAT_SECS=60
            owner_checks=0
            build_host_lease_owner_is_alive() {
              owner_checks=$((owner_checks + 1))
              [ "$owner_checks" -eq 1 ]
            }
            sleep() { printf 'sleep:%s\n' "$1" >&2; }

            build_host_lease_heartbeat 1 1
            """
        )

        self.assertEqual("PING", result.stdout.strip())
        self.assertEqual("sleep:15", result.stderr.strip())

    def test_build_lease_uses_dedicated_ssh_and_runtime_state(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            BUILD_HOST_LEASE_HEARTBEAT_SECS=1
            test_root="$(dirname "$NIXBOT_HOST_AGENT")"
            args_file="$test_root/lease-args"
            prepare_role_host_ssh_context() {
              local -n target_ref="$2" opts_ref="$3" nix_opts_ref="$4"
              target_ref=nixbot@builder
              opts_ref=(-o ControlMaster=auto -o ControlPath=/tmp/shared)
              nix_opts_ref=''
            }
            ssh() {
              printf '%s\n' "$*" >"$args_file"
              exec bash -c '
                printf "READY\\n"
                while read -r heartbeat; do
                  [ "$heartbeat" = PING ] || exit 2
                done
              '
            }

            start_build_host_lease
            wait_for_build_host_lease epoch && printf 'ready:%s\n' "$epoch"
            cat "$args_file"
            stop_build_host_lease
            [ -z "$BUILD_HOST_LEASE_PID" ] && printf 'stopped\n'
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("ready:1", lines[0])
        self.assertIn("ControlMaster=no", lines[1])
        self.assertIn("ControlPath=none", lines[1])
        self.assertNotIn("ControlMaster=auto", lines[1])
        self.assertNotIn("ControlPath=/tmp/shared", lines[1])
        self.assertIn("/run/current-system/sw/bin/bash", lines[1])
        self.assertIn("/run/current-system/sw/bin/flock", lines[1])
        self.assertIn("/nix/var/nix", lines[1])
        self.assertIn("hold", lines[1])
        self.assertNotIn("abird-nix-build-lease", lines[1])
        self.assertEqual("stopped", lines[2])

    def test_build_lease_command_is_controller_owned(self):
        result = self.run_script(
            """
            init_vars
            build_host_lease_remote_command hold
            """
        )

        command = result.stdout.strip()
        self.assertIn("/run/current-system/sw/bin/bash", command)
        self.assertIn("/run/current-system/sw/bin/flock", command)
        self.assertIn("/nix/var/nix", command)
        self.assertIn("hold", command)
        self.assertNotIn("abird-nix-build-lease", command)
        self.assertNotIn("bootstrap", command)

    def test_build_lease_reconnects_with_fresh_budget(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=builder
            BUILD_HOST_LEASE_HEARTBEAT_SECS=1
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=2
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=0
            test_root="$(dirname "$NIXBOT_HOST_AGENT")"
            attempt_file="$test_root/lease-attempt"
            printf '0\n' >"$attempt_file"
            prepare_role_host_ssh_context() {
              local -n target_ref="$2" opts_ref="$3" nix_opts_ref="$4"
              target_ref=nixbot@builder
              opts_ref=()
              nix_opts_ref=''
            }
            ssh() {
              local attempt
              exec 9>"$attempt_file.lock"
              flock 9
              attempt="$(cat "$attempt_file")"
              attempt=$((attempt + 1))
              printf '%s\n' "$attempt" >"$attempt_file"
              flock -u 9
              printf 'READY\n'
              while read -r heartbeat; do
                [ "$heartbeat" = PING ] || return 2
                if [ "$attempt" -lt 3 ]; then
                  sleep 0.3
                  return 255
                fi
              done
            }

            start_build_host_lease
            for _ in $(seq 1 80); do
              attempts="$(cat "$attempt_file")"
              state="$(cat "$BUILD_HOST_LEASE_STATE_FILE")"
              if [ "$attempts" -ge 3 ] && [[ "$state" == 'ready 3 '* ]]; then
                break
              fi
              sleep 0.1
            done
            printf 'attempts=%s state=%s\n' \
              "$(cat "$attempt_file")" \
              "$(awk '{ print $1, $2 }' "$BUILD_HOST_LEASE_STATE_FILE")"
            stop_build_host_lease
            """
        )

        line = result.stdout.strip()
        self.assertEqual("attempts=3 state=ready 3", line)

    def test_remote_build_path_preparation_routes_by_store_identity(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=local-copy
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            build_host_shares_store_with_node() {
              [ "$1" = builder ]
            }
            ensure_remote_build_output_available() { :; }
            validate_build_host_closure_on_prepared_target() {
              printf 'validate:%s:%s\n' "$1" "$2"
            }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s\n' "$1" "$2"
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'relay:%s:%s\n' "$1" "$2"
            }
            prepare_remote_build_system_path_on_prepared_target builder /nix/store/system
            prepare_remote_build_system_path_on_prepared_target relay-target /nix/store/system
            BUILD_HOST_DEPLOY_MODE=cache
            prepare_remote_build_system_path_on_prepared_target cache-target /nix/store/system
            """
        )

        self.assertEqual(
            [
                "validate:builder:/nix/store/system",
                "relay:relay-target:/nix/store/system",
                "cache:cache-target:/nix/store/system",
            ],
            result.stdout.splitlines(),
        )

    def test_local_relay_prepares_primary_deploy_context(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            PREP_DEPLOY_LOCAL_EXEC=0
            PREP_USING_BOOTSTRAP_FALLBACK=1
            PREP_DEPLOY_SSH_TARGET=operator@target
            PREP_DEPLOY_NIX_SSHOPTS=
            prepare_deploy_context() {
              printf 'prepare:%s:%s\n' "$1" "$2"
              PREP_USING_BOOTSTRAP_FALLBACK=0
              PREP_DEPLOY_SSH_TARGET=nixbot@target
            }
            format_ssh_store_uri() { printf 'ssh-ng://%s\n' "$1"; }
            run_remote_store_command_with_retry() {
              printf 'relay:%s:%s:%s\n' "$2" "${13}" "${15}"
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target \
              target /nix/store/system http://cache:5000 cache-key
            """
        )

        self.assertEqual(
            [
                "==> Local relay deploy for target needs primary deploy user; rechecking primary target",
                "prepare:target:primary-only",
                "relay:Build-cache relay to target:http://cache:5000:ssh-ng://nixbot@target",
            ],
            result.stdout.splitlines(),
        )

    def test_local_relay_preserves_primary_context_failure(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            PREP_DEPLOY_LOCAL_EXEC=0
            PREP_USING_BOOTSTRAP_FALLBACK=1
            PREP_DEPLOY_SSH_TARGET=operator@target
            prepare_deploy_context() {
              printf 'prepare:%s:%s\n' "$1" "$2"
              return 143
            }
            if copy_system_path_from_build_cache_via_local_to_prepared_target \
              target /nix/store/system http://cache:5000 cache-key; then
              printf 'rc=unexpected-success\n'
            else
              printf 'rc=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(
            [
                "==> Local relay deploy for target needs primary deploy user; rechecking primary target",
                "prepare:target:primary-only",
                "rc=143",
            ],
            result.stdout.splitlines(),
        )

    def test_local_relay_imports_remote_build_for_local_target(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            PREP_DEPLOY_LOCAL_EXEC=1
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s:%s:%s:%s\n' "$1" "$2" "$3" "$4" "$5"
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target \
              target /nix/store/system http://cache:5000 cache-key
            """
        )

        self.assertEqual(
            ["cache:target:/nix/store/system:retry:http://cache:5000:cache-key"],
            result.stdout.splitlines(),
        )

    def test_auto_remote_build_path_prefers_target_and_falls_back_to_local_relay(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=auto
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            build_host_shares_store_with_node() { return 1; }
            remote_build_deploy_uses_local_relay() { return 1; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s:%s\n' "$1" "$2" "$3"
              case "$1" in
                target-unreachable|both-unreachable|relay-interrupted) return 7 ;;
                interrupted) return 130 ;;
              esac
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'relay:%s:%s\n' "$1" "$2"
              case "$1" in
                both-unreachable) return 8 ;;
                relay-interrupted) return 143 ;;
              esac
            }
            prepare_remote_build_system_path_on_prepared_target target-reachable /nix/store/system
            prepare_remote_build_system_path_on_prepared_target target-unreachable /nix/store/system
            if prepare_remote_build_system_path_on_prepared_target both-unreachable /nix/store/system; then
              printf 'both-unreachable=unexpected-success\n'
            else
              printf 'both-unreachable=%s\n' "$?"
            fi
            if prepare_remote_build_system_path_on_prepared_target interrupted /nix/store/system; then
              printf 'interrupted=unexpected-success\n'
            else
              printf 'interrupted=%s\n' "$?"
            fi
            if prepare_remote_build_system_path_on_prepared_target relay-interrupted /nix/store/system; then
              printf 'relay-interrupted=unexpected-success\n'
            else
              printf 'relay-interrupted=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(
            [
                "cache:target-reachable:/nix/store/system:once",
                "cache:target-unreachable:/nix/store/system:once",
                "relay:target-unreachable:/nix/store/system",
                "cache:both-unreachable:/nix/store/system:once",
                "relay:both-unreachable:/nix/store/system",
                "both-unreachable=8",
                "cache:interrupted:/nix/store/system:once",
                "interrupted=130",
                "cache:relay-interrupted:/nix/store/system:once",
                "relay:relay-interrupted:/nix/store/system",
                "relay-interrupted=143",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "warning: Target-side build-cache copy to target-unreachable did not complete in auto mode",
            result.stderr,
        )

    def test_auto_proxy_metadata_does_not_select_local_relay(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=auto
            NIXBOT_HOSTS_JSON='{
              "jump-target": {"proxyJump": "parent"},
              "command-target": {"proxyCommand": "proxy-helper"}
            }'
            build_host_matches_cache_host() { return 0; }
            build_host_shares_store_with_node() { return 1; }
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s:%s\n' "$1" "$2" "$3"
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'unexpected-relay:%s\n' "$1"
            }
            prepare_remote_build_system_path_on_prepared_target jump-target /nix/store/system
            prepare_remote_build_system_path_on_prepared_target command-target /nix/store/system
            """
        )

        self.assertEqual(
            [
                "cache:jump-target:/nix/store/system:once",
                "cache:command-target:/nix/store/system:once",
            ],
            result.stdout.splitlines(),
        )

    def test_auto_resolves_common_cache_context_once_across_fallback(self):
        calls = self.work_dir / "cache-context-calls"
        result = self.run_script(
            f"""
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=auto
            PREP_DEPLOY_LOCAL_EXEC=0
            build_host_shares_store_with_node() {{ return 1; }}
            remote_build_deploy_uses_local_relay() {{ return 1; }}
            build_host_cache_url_for() {{
              printf 'cache-url\n' >>{calls}
              printf 'http://cache:5000\n'
            }}
            target_trusted_public_keys_for_copy() {{
              printf 'trust\n' >>{calls}
              printf 'cache-key\n'
            }}
            copy_system_path_from_build_cache_to_prepared_target() {{
              printf 'cache:%s:%s:%s\n' "$1" "$2" "$3"
              return 7
            }}
            copy_system_path_from_build_cache_via_local_to_prepared_target() {{
              printf 'relay:%s:%s:%s:%s\n' "$1" "$2" "$3" "$4"
            }}
            prepare_remote_build_system_path_on_prepared_target target /nix/store/system
            cat {calls}
            """
        )

        self.assertEqual(
            [
                "cache:target:/nix/store/system:once",
                "relay:target:/nix/store/system:http://cache:5000:cache-key",
                "cache-url",
                "trust",
            ],
            result.stdout.splitlines(),
        )

    def test_auto_common_cache_context_failure_does_not_fall_back(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=auto
            build_host_shares_store_with_node() { return 1; }
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { return 7; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'unexpected-cache\n'
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'unexpected-relay\n'
            }
            if prepare_remote_build_system_path_on_prepared_target target /nix/store/system; then
              printf 'rc=unexpected-success\n'
            else
              printf 'rc=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(["rc=7"], result.stdout.splitlines())

    def test_auto_local_target_does_not_repeat_failed_cache_route(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=auto
            PREP_DEPLOY_LOCAL_EXEC=1
            build_host_shares_store_with_node() { return 1; }
            remote_build_deploy_uses_local_relay() { return 1; }
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s:%s\n' "$1" "$2" "$3"
              return 7
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'unexpected-relay\n'
            }
            if prepare_remote_build_system_path_on_prepared_target target /nix/store/system; then
              printf 'rc=unexpected-success\n'
            else
              printf 'rc=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(
            ["cache:target:/nix/store/system:once", "rc=7"],
            result.stdout.splitlines(),
        )

    def test_explicit_local_copy_mode_does_not_fall_back_to_target_cache(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=local-copy
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            build_host_shares_store_with_node() { return 1; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'unexpected-cache\n'
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'relay:%s:%s\n' "$1" "$2"
              return 7
            }
            if prepare_remote_build_system_path_on_prepared_target target /nix/store/system; then
              printf 'rc=unexpected-success\n'
            else
              printf 'rc=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(
            ["relay:target:/nix/store/system", "rc=7"],
            result.stdout.splitlines(),
        )

    def test_explicit_cache_mode_does_not_fall_back_to_local_relay(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            BUILD_HOST_DEPLOY_MODE=cache
            build_host_cache_url_for() { printf 'http://cache:5000\n'; }
            target_trusted_public_keys_for_copy() { printf 'cache-key\n'; }
            build_host_shares_store_with_node() { return 1; }
            remote_build_deploy_uses_local_relay() { return 1; }
            copy_system_path_from_build_cache_to_prepared_target() {
              printf 'cache:%s:%s:%s\n' "$1" "$2" "${3:-retry}"
              return 7
            }
            copy_system_path_from_build_cache_via_local_to_prepared_target() {
              printf 'unexpected-relay\n'
            }
            if prepare_remote_build_system_path_on_prepared_target target /nix/store/system; then
              printf 'rc=unexpected-success\n'
            else
              printf 'rc=%s\n' "$?"
            fi
            """
        )

        self.assertEqual(
            ["cache:target:/nix/store/system:retry", "rc=7"],
            result.stdout.splitlines(),
        )

    def test_target_cache_copy_retry_policy_selects_outer_retry(self):
        result = self.run_script(
            """
            init_vars
            BUILD_HOST=build-host
            run_prepared_cache_copy_with_retry() {
              printf 'retry:%s:%s:%s\n' "$1" "$2" "$3"
            }
            ensure_remote_build_output_available() { :; }
            run_prepared_root_command_with_retry() {
              printf 'once:%s:%s\n' "$1" "$2"
            }
            copy_system_path_from_build_cache_to_prepared_target \
              target /nix/store/system retry http://cache:5000 cache-key
            copy_system_path_from_build_cache_to_prepared_target \
              target /nix/store/system once http://cache:5000 cache-key
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual(2, len(lines))
        self.assertTrue(lines[0].startswith("retry:target:/nix/store/system:nix "))
        self.assertIn("copy --from http://cache:5000 /nix/store/system", lines[0])
        self.assertTrue(lines[1].startswith("once:Build-cache copy to target:nix "))
        self.assertIn("copy --from http://cache:5000 /nix/store/system", lines[1])

    def test_target_cache_trust_evaluation_preserves_signals(self):
        result = self.run_script(
            """
            init_vars
            host_nix_config_for() { printf 'target\n'; }
            run_supervised_stdout_capture() { return "$SIGNAL_RC"; }
            for SIGNAL_RC in 130 143; do
              if target_trusted_public_keys_for_copy target; then
                printf '%s=unexpected-success\n' "$SIGNAL_RC"
              else
                printf '%s=%s\n' "$SIGNAL_RC" "$?"
              fi
            done
            """
        )

        self.assertEqual(["130=130", "143=143"], result.stdout.splitlines())

    def test_transport_retry_policy_and_backoff_are_narrow(self):
        result = self.run_script(
            """
            init_vars
            for rc in 124 255 1 2 130 143; do
              if transport_status_is_retryable "$rc"; then
                printf '%s=retry\n' "$rc"
              else
                printf '%s=stop\n' "$rc"
              fi
            done
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=7
            transport_retry_backoff_seconds 1
            transport_retry_backoff_seconds 2
            transport_retry_backoff_seconds 3
            primary_probe_failure_is_temporary_transport 'ssh: connect to host 10.0.0.1 port 22: Connection timed out' && printf 'timeout=temporary\n'
            primary_probe_failure_is_temporary_transport 'kex_exchange_identification: Connection closed by remote host' && printf 'kex=temporary\n'
            primary_probe_failure_is_temporary_transport 'switch-to-configuration failed' || printf 'activation=permanent\n'
            """
        )

        self.assertEqual(
            [
                "124=retry",
                "255=retry",
                "1=stop",
                "2=stop",
                "130=stop",
                "143=stop",
                "0",
                "7",
                "14",
                "timeout=temporary",
                "kex=temporary",
                "activation=permanent",
            ],
            result.stdout.splitlines(),
        )

    def test_build_cache_copy_retries_cold_cache_failure(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=3
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=2
            attempts=0
            refreshes=0
            recoveries=0
            ensure_remote_build_output_available() {
              recoveries=$((recoveries + 1))
            }
            run_prepared_root_command_with_retry() {
              attempts=$((attempts + 1))
              [ "$attempts" -ge 2 ]
            }
            sleep_for_retry_or_signal() {
              printf 'sleep=%s\n' "$1"
            }
            refresh_prepared_primary_target() {
              refreshes=$((refreshes + 1))
            }
            run_prepared_cache_copy_with_retry abird-ci /nix/store/system 'nix copy system'
            printf 'attempts=%s refreshes=%s recoveries=%s\n' "$attempts" "$refreshes" "$recoveries"
            """
        )

        self.assertEqual(
            ["sleep=2", "attempts=2 refreshes=1 recoveries=2"],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "Build-cache copy to abird-ci failed; retrying (2/3) in 2s",
            result.stderr,
        )

    def test_ssh_context_uses_configured_connect_timeout(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_SSH_CONNECT_TIMEOUT_SECS=42
            init_known_hosts_ssh_context 1 /tmp/known ssh_opts nix_sshopts
            printf 'ssh:%s\n' "${ssh_opts[*]}"
            printf 'nix:%s\n' "$nix_sshopts"
            """
        )

        lines = result.stdout.splitlines()
        self.assertIn("-o ConnectTimeout=42", lines[0])
        self.assertIn("-o ConnectTimeout=42", lines[1])
        self.assertNotIn("ConnectTimeout=10", result.stdout)

    def test_bounded_ssh_timeout_terminates_proxy_process_group(self):
        fake_bin = self.work_dir / "fake-bin"
        fake_bin.mkdir()
        proxy_pid_file = self.work_dir / "proxy.pid"
        fake_ssh = fake_bin / "ssh"
        fake_ssh.write_text(
            textwrap.dedent(
                """\
                #!/usr/bin/env bash
                set -Eeuo pipefail
                sleep 300 &
                proxy_pid="$!"
                printf '%s\n' "$proxy_pid" >"$TEST_PROXY_PID_FILE"
                wait "$proxy_pid"
                """
            ),
            encoding="utf-8",
        )
        fake_ssh.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            RUN_TARGET_COMMAND_TIMEOUT_SECS=1
            set +e
            run_target_command 0 nixbot@app 0 true
            rc="$?"
            set -e
            proxy_pid="$(cat "$TEST_PROXY_PID_FILE")"
            if kill -0 "$proxy_pid" 2>/dev/null; then
              printf 'proxy=alive rc=%s\n' "$rc"
              kill "$proxy_pid" 2>/dev/null || true
            else
              printf 'proxy=terminated rc=%s\n' "$rc"
            fi
            """,
            env={
                "PATH": f"{fake_bin}:{os.environ['PATH']}",
                "TEST_PROXY_PID_FILE": str(proxy_pid_file),
            },
        )

        self.assertEqual("proxy=terminated rc=124\n", result.stdout)

    def test_control_master_clear_retires_only_the_matching_socket(self):
        control_dir = self.work_dir / "ssh"
        result = self.run_script(
            f"""
            init_vars
            TMP_SSH_DIR={control_dir}
            mkdir -p "$TMP_SSH_DIR"
            control_path="$(control_master_socket_path app primary)"
            : >"$control_path"
            pgrep() {{ printf '111\n222\n'; }}
            control_master_process_uses_socket() {{ [ "$1" = 111 ]; }}
            terminate_pid_tree() {{ printf 'terminate:%s:%s\n' "$1" "$2"; }}
            sleep() {{ printf 'sleep:%s\n' "$1"; }}
            kill() {{ [ "$1" != -0 ]; }}
            clear_control_master_socket app primary
            [ ! -e "$control_path" ] && printf 'socket=removed\n'
            """
        )

        self.assertEqual(
            ["terminate:111:TERM", "sleep:0.1", "socket=removed"],
            result.stdout.splitlines(),
        )

    def test_generated_proxy_hop_has_bounded_transport_liveness(self):
        proxy_script = self.work_dir / "proxy.sh"
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_SSH_CONNECT_TIMEOUT_SECS=17
            NIXBOT_SSH_SERVER_ALIVE_INTERVAL_SECS=9
            NIXBOT_SSH_SERVER_ALIVE_COUNT_MAX=2
            write_proxy_command_script \
              {proxy_script} /tmp/known target:22 jump 22 '' ''
            bash -n {proxy_script}
            cat {proxy_script}
            """
        )

        self.assertIn("-o BatchMode=yes", result.stdout)
        self.assertIn("connect_timeout=17", result.stdout)
        self.assertIn("server_alive_interval=9", result.stdout)
        self.assertIn("server_alive_count_max=2", result.stdout)
        self.assertIn('-o "ConnectTimeout=${connect_timeout}"', result.stdout)

    def test_retry_transport_command_retries_ssh_failures_and_stops_on_permanent_failures(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=3
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=1
            sleep() { printf 'sleep:%s\n' "$1"; }
            retry_hook() { printf 'hook\n'; }
            attempts=0
            flaky_ssh() {
              attempts=$((attempts + 1))
              printf 'attempt:%s\n' "$attempts"
              [ "$attempts" -ge 3 ] && return 0
              return 255
            }
            retry_transport_command 'SSH probe for app' retry_hook flaky_ssh
            printf 'final-attempts:%s\n' "$attempts"

            attempts=0
            permanent_failure() {
              attempts=$((attempts + 1))
              printf 'permanent-attempt:%s\n' "$attempts"
              return 1
            }
            set +e
            retry_transport_command 'Activation for app' retry_hook permanent_failure
            rc=$?
            set -e
            printf 'permanent-rc:%s attempts:%s\n' "$rc" "$attempts"
            """,
        )

        self.assertEqual(
            [
                "attempt:1",
                "sleep:1",
                "hook",
                "attempt:2",
                "sleep:2",
                "hook",
                "attempt:3",
                "final-attempts:3",
                "permanent-attempt:1",
                "permanent-rc:1 attempts:1",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn("SSH probe for app transport unavailable; retrying (2/3) in 1s", result.stderr)
        self.assertIn("SSH probe for app transport unavailable; retrying (3/3) in 2s", result.stderr)
        self.assertNotIn("Activation for app transport unavailable", result.stderr)

    def test_prepared_deploy_command_preserves_transport_status_for_retry(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=3
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=1
            PREP_DEPLOY_NODE=app
            PREP_DEPLOY_SSH_TARGET=nixbot@app
            PREP_DEPLOY_LOCAL_EXEC=0
            PREP_USING_BOOTSTRAP_FALLBACK=0
            PREP_DEPLOY_SSH_OPTS=()
            sleep() { printf 'sleep:%s\n' "$1"; }
            refresh_prepared_primary_target() { printf 'refresh\n'; }
            mark_primary_ready() { printf 'ready:%s\n' "$1"; }
            attempts=0
            run_target_command() {
              attempts=$((attempts + 1))
              printf 'attempt:%s\n' "$attempts"
              [ "$attempts" -ge 3 ] && return 0
              return 255
            }
            run_prepared_deploy_command_with_retry 0 'Prepared deploy for app' 'true'
            printf 'final-attempts:%s\n' "$attempts"
            """,
        )

        self.assertEqual(
            [
                "attempt:1",
                "sleep:1",
                "refresh",
                "attempt:2",
                "sleep:2",
                "refresh",
                "attempt:3",
                "ready:app",
                "final-attempts:3",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn("Prepared deploy for app transport unavailable; retrying (2/3) in 1s", result.stderr)
        self.assertIn("Prepared deploy for app transport unavailable; retrying (3/3) in 2s", result.stderr)

    def test_remote_health_check_reads_durable_user_holds_from_host_agent(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "hold_list",
            "result": {
                "count": 2,
                "holds": [
                    {
                        "resource": "service:zulip",
                        "services": [
                            {
                                "scope": "user",
                                "user": "abird",
                                "unit": "abird-zulip.service",
                            },
                            {"scope": "system", "unit": "postgresql.service"},
                        ],
                    },
                    {
                        "resource": "service:duplicate",
                        "services": [
                            {
                                "scope": "user",
                                "user": "abird",
                                "unit": "abird-zulip.service",
                            }
                        ],
                    },
                ],
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_HOLD_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_held_user_units
            """,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_HOLD_RESPONSE": json.dumps(response),
            },
        )

        self.assertEqual(["abird\tabird-zulip.service"], result.stdout.splitlines())

    def test_remote_health_check_skips_hold_integration_when_agent_is_absent(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_MISSING_HOST_AGENT"
            output="$(_remote_health_check_held_user_units)"
            printf 'rc:%s output:%s\n' "$?" "$output"
            """,
            env={"TEST_MISSING_HOST_AGENT": str(self.work_dir / "missing-host-agent")},
        )

        self.assertEqual(["rc:0 output:"], result.stdout.splitlines())
        self.assertEqual("", result.stderr)

    def test_remote_health_check_rejects_invalid_installed_agent_hold_state(self):
        agent = self.work_dir / "abird-host-agent"
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' '{{\"ok\":true}}'\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_held_user_units
            """,
            check=False,
            env={"TEST_HOST_AGENT": str(agent)},
        )

        self.assertEqual(1, result.returncode)
        self.assertIn("invalid durable host-agent hold response", result.stderr)

    def test_remote_health_check_reports_safely_deferred_resources(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "agent_status",
            "result": {
                "status_schema_version": 3,
                "configuration_revision": "0123456789abcdef",
                "deferred_resources": {
                    "count": 1,
                    "resources": [
                        {
                            "resource": "service:zulip",
                            "transaction_id": "zulip-tearoff--item-001",
                            "projection_id": "zulip-tearoff",
                            "state": "active",
                            "reason": "activation_job_specification_conflict",
                            "detail": "terminal failed activation job differs",
                            "generation": 3,
                            "isolated": True,
                        }
                    ],
                }
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_deferred_resources abird-zulip
            """,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_AGENT_RESPONSE": json.dumps(response),
            },
        )

        evidence = json.loads(result.stdout)
        self.assertEqual(1, evidence["schema_version"])
        self.assertEqual("host_agent_generation_evidence", evidence["operation"])
        self.assertEqual("resource-deferred", evidence["result"]["kind"])
        self.assertEqual("desired-resource-state", evidence["result"]["domain"])
        self.assertEqual("zulip-tearoff--item-001", evidence["result"]["transaction_id"])
        self.assertEqual("zulip-tearoff", evidence["result"]["projection_id"])
        self.assertEqual("service:zulip", evidence["result"]["resource"])
        self.assertEqual("deferred-held", evidence["result"]["status"])
        self.assertEqual("abird-zulip", evidence["result"]["host"])
        self.assertEqual(
            "terminal failed activation job differs", evidence["result"]["detail"]
        )

    def test_remote_health_check_requires_explicit_nixbot_host_identity(self):
        result = self.run_script(
            """
            init_vars
            hostname() { printf 'ambient-kernel-host\n'; }
            set +e
            _remote_health_check_deferred_resources
            missing_rc=$?
            _remote_health_check_deferred_resources '../ambient-kernel-host'
            invalid_rc=$?
            set -e
            printf 'missing-rc:%s\ninvalid-rc:%s\n' "$missing_rc" "$invalid_rc"
            """,
        )

        self.assertEqual(["missing-rc:1", "invalid-rc:1"], result.stdout.splitlines())
        self.assertIn(
            "deferred-resource evidence requires an exact Nixbot host identity",
            result.stderr,
        )
        self.assertNotIn("ambient-kernel-host", result.stdout)

    def test_remote_health_check_rejects_unbound_schema_three_status(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "agent_status",
            "result": {
                "status_schema_version": 3,
                "deferred_resources": {"count": 0, "resources": []},
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_deferred_resources abird-zulip
            """,
            check=False,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_AGENT_RESPONSE": json.dumps(response),
            },
        )

        self.assertEqual(1, result.returncode)
        self.assertIn("invalid or unsafe deferred host-agent resource response", result.stderr)

    def test_remote_health_check_rejects_schema_three_deferral_without_identity(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "agent_status",
            "result": {
                "status_schema_version": 3,
                "configuration_revision": "0123456789abcdef",
                "deferred_resources": {
                    "count": 1,
                    "resources": [
                        {
                            "resource": "service:zulip",
                            "state": "active",
                            "reason": "activation_failed",
                            "generation": 3,
                            "isolated": True,
                        }
                    ],
                },
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_deferred_resources abird-zulip
            """,
            check=False,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_AGENT_RESPONSE": json.dumps(response),
            },
        )

        self.assertEqual(1, result.returncode)
        self.assertIn("invalid or unsafe deferred host-agent resource response", result.stderr)

    def test_remote_health_check_rejects_duplicate_deferred_resource_evidence(self):
        agent = self.work_dir / "abird-host-agent"
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        for version in (2, 3):
            with self.subTest(version=version):
                resource = {
                    "resource": "service:zulip",
                    "state": "active",
                    "reason": "activation_failed",
                    "generation": 3,
                    "isolated": True,
                }
                result_fields = {
                    "status_schema_version": version,
                    "deferred_resources": {
                        "count": 2,
                        "resources": [
                            resource,
                            {**resource, "reason": "activation_job_specification_conflict"},
                        ],
                    },
                }
                if version == 3:
                    result_fields["configuration_revision"] = "0123456789abcdef"
                    for item in result_fields["deferred_resources"]["resources"]:
                        item["transaction_id"] = "zulip-tearoff--item-001"
                        item["projection_id"] = "zulip-tearoff"
                response = {
                    "ok": True,
                    "operation": "agent_status",
                    "result": result_fields,
                }
                result = self.run_script(
                    """
                    init_vars
                    NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
                    _remote_health_check_deferred_resources abird-zulip
                    """,
                    check=False,
                    env={
                        "TEST_HOST_AGENT": str(agent),
                        "TEST_AGENT_RESPONSE": json.dumps(response),
                    },
                )

                self.assertEqual(1, result.returncode)
                self.assertIn(
                    "invalid or unsafe deferred host-agent resource response",
                    result.stderr,
                )

    def test_remote_health_check_rejects_invalid_deferred_resource_scalars(self):
        agent = self.work_dir / "abird-host-agent"
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        for field, invalid_value in (
            ("generation", -1),
            ("generation", 1.5),
            ("detail", 7),
        ):
            with self.subTest(field=field, invalid_value=invalid_value):
                resource = {
                    "resource": "service:zulip",
                    "state": "active",
                    "reason": "activation_failed",
                    "generation": 3,
                    "isolated": True,
                    field: invalid_value,
                }
                response = {
                    "ok": True,
                    "operation": "agent_status",
                    "result": {
                        "status_schema_version": 2,
                        "deferred_resources": {
                            "count": 1,
                            "resources": [resource],
                        },
                    },
                }
                result = self.run_script(
                    """
                    init_vars
                    NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
                    _remote_health_check_deferred_resources abird-zulip
                    """,
                    check=False,
                    env={
                        "TEST_HOST_AGENT": str(agent),
                        "TEST_AGENT_RESPONSE": json.dumps(response),
                    },
                )

                self.assertEqual(1, result.returncode)
                self.assertIn(
                    "invalid or unsafe deferred host-agent resource response",
                    result.stderr,
                )

    def test_remote_health_check_accepts_legacy_agent_without_deferral_schema(self):
        agent = self.work_dir / "abird-host-agent"
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' '{{\"ok\":true,\"operation\":\"agent_status\",\"result\":{{\"schema_version\":1}}}}'\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            output="$(_remote_health_check_deferred_resources abird-zulip)"
            printf 'rc:%s output:%s\n' "$?" "$output"
            """,
            env={"TEST_HOST_AGENT": str(agent)},
        )

        self.assertEqual(["rc:0 output:"], result.stdout.splitlines())

    def test_remote_health_check_accepts_historical_schema_two_deferrals(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "agent_status",
            "result": {
                "status_schema_version": 2,
                "deferred_resources": {
                    "count": 2,
                    "resources": [
                        {
                            "resource": "service:zulip",
                            "state": "active",
                            "reason": "activation_job_specification_conflict",
                            "generation": 3,
                            "isolated": True,
                        },
                        {
                            "resource": "service:forgejo",
                            "reason": "activation_job_specification_conflict",
                            "detail": None,
                            "generation": 8,
                            "isolated": True,
                        },
                    ],
                },
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_deferred_resources abird-zulip
            """,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_AGENT_RESPONSE": json.dumps(response),
            },
        )

        evidence = [json.loads(line)["result"] for line in result.stdout.splitlines()]
        self.assertEqual(
            ["service:forgejo", "service:zulip"],
            sorted(item["resource"] for item in evidence),
        )
        self.assertTrue(all("transaction_id" not in item for item in evidence))
        self.assertTrue(all("projection_id" not in item for item in evidence))
        self.assertTrue(all(item["status"] == "deferred-held" for item in evidence))
        self.assertNotIn(
            "state",
            next(
                item for item in evidence if item["resource"] == "service:forgejo"
            ),
        )
        self.assertNotIn(
            "detail",
            next(
                item for item in evidence if item["resource"] == "service:forgejo"
            ),
        )

    def test_remote_health_check_rejects_unsafe_deferred_resource(self):
        agent = self.work_dir / "abird-host-agent"
        response = {
            "ok": True,
            "operation": "agent_status",
            "result": {
                "status_schema_version": 2,
                "deferred_resources": {
                    "count": 1,
                    "resources": [
                        {
                            "resource": "service:zulip",
                            "state": "active",
                            "reason": "activation_failed",
                            "generation": 3,
                            "isolated": False,
                        }
                    ],
                }
            },
        }
        agent.write_text(
            f"#!{shutil.which('bash')}\nprintf '%s\\n' \"$TEST_AGENT_RESPONSE\"\n",
            encoding="utf-8",
        )
        agent.chmod(0o755)

        result = self.run_script(
            """
            init_vars
            NIXBOT_HOST_AGENT="$TEST_HOST_AGENT"
            _remote_health_check_deferred_resources abird-zulip
            """,
            check=False,
            env={
                "TEST_HOST_AGENT": str(agent),
                "TEST_AGENT_RESPONSE": json.dumps(response),
            },
        )

        self.assertEqual(1, result.returncode)
        self.assertIn("invalid or unsafe deferred host-agent resource response", result.stderr)

    def test_remote_health_check_names_safe_deferred_resource_without_failing_host(self):
        result = self.run_script(
            """
            init_vars
            systemctl() { :; }
            _remote_managed_user_names() { :; }
            _remote_health_check_held_user_units() { :; }
            _remote_health_check_deferred_resources() {
              printf '%s\n' '{"schema_version":1,"operation":"host_agent_generation_evidence","result":{"kind":"resource-deferred","domain":"desired-resource-state","host":"abird-zulip","transaction_id":"zulip-tearoff--item-001","projection_id":"zulip-tearoff","resource":"service:zulip","status":"deferred-held","state":"active","generation":3,"reason":"activation_failed","isolated":true}}'
            }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_post_switch_user_health_check_once '' test-host
            """
        )

        self.assertIn(
            "[health-check] host generation deployed with safely deferred held resources:",
            result.stderr,
        )
        self.assertIn(
            '[host-agent-generation-evidence] {"schema_version":1,"operation":"host_agent_generation_evidence"',
            result.stderr,
        )
        self.assertIn("[health-check] ok", result.stderr)

    def test_remote_health_check_accepts_inactive_held_service(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { :; }
            _remote_health_check_held_user_units() {
              printf 'abird\tabird-zulip.service\n'
            }
            _remote_health_check_expected_user_units() {
              [ "$1" = abird ] && [ "$2" = abird-zulip.service ] || return 1
              printf 'abird-managed.target\n'
            }
            _remote_health_check_expected_runtime() {
              [ "$1" = abird ] && [ "$2" = abird-zulip.service ]
            }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user show"*"abird-zulip.service"*)
                  printf '%s\n' \
                    'LoadState=loaded' \
                    'ActiveState=inactive' \
                    'SubState=dead' \
                    'NeedDaemonReload=no'
                  ;;
                *"systemctl --user show"*"abird-managed.target"*)
                  printf '%s\n' \
                    'LoadState=loaded' \
                    'ActiveState=active' \
                    'SubState=active' \
                    'NeedDaemonReload=no'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:0"], result.stdout.splitlines())
        self.assertIn("durable held user units are stopped", result.stderr)
        self.assertIn("unit=abird-zulip.service hold=active", result.stderr)
        self.assertIn("[health-check] ok", result.stderr)
        self.assertNotIn("expected compose runtime", result.stderr)

    def test_remote_health_check_rejects_active_held_service(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\n'; }
            _remote_health_check_held_user_units() {
              printf 'abird\tabird-zulip.service\n'
            }
            _remote_health_check_expected_user_units() { :; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user show"*"abird-zulip.service"*)
                  printf '%s\n' \
                    'LoadState=loaded' \
                    'ActiveState=active' \
                    'SubState=running' \
                    'NeedDaemonReload=no'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("FAILED durable held user units", result.stderr)
        self.assertIn("hold=active state=active/running", result.stderr)
        self.assertIn("FAILED — service failures detected", result.stderr)

    def test_remote_health_check_waits_through_starting_state(self):
        result = self.run_script(
            """
            init_vars
            calls=0
            sleep() { printf 'sleep:%s\n' "$1"; }
            _remote_health_check_baseline_timer_units() { :; }
            _remote_health_check_starting_timeout_seconds() { printf '30\n'; }
            _remote_post_switch_user_health_check_once() {
              calls=$((calls + 1))
              printf 'once:%s\n' "$calls"
              [ "$calls" -ge 3 ] && return 0
              return 2
            }
            _remote_post_switch_user_health_check '' test-host
            printf 'calls:%s\n' "$calls"
            """,
        )

        self.assertEqual(
            [
                "once:1",
                "sleep:5",
                "once:2",
                "sleep:5",
                "once:3",
                "calls:3",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn("[health-check] waiting up to 30s for deployment work to settle", result.stderr)

    def test_remote_health_check_ignores_preexisting_timer_work(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "list-units --state=activating,deactivating,reloading --type=service --no-legend --plain")
                  printf 'fstrim.service loaded activating start start Discard unused blocks\n'
                  ;;
                "show fstrim.service --property=TriggeredBy --value")
                  printf 'fstrim.timer\n'
                  ;;
              esac
            }
            _remote_managed_user_names() { :; }
            _remote_health_check_held_user_units() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }

            _remote_post_switch_user_health_check '' test-host
            """,
        )

        self.assertIn("[health-check] ok", result.stderr)
        self.assertIn(
            "[health-check] pre-existing timer work does not block deployment health:",
            result.stderr,
        )
        self.assertIn("fstrim.service", result.stderr)
        self.assertNotIn("deployment work still settling", result.stderr)

    def test_remote_health_check_fails_isolated_unhealthy_podman(self):
        result = self.run_script(
            """
            init_vars
            systemctl() { :; }
            _remote_managed_user_names() { :; }
            _remote_health_check_podman_unhealthy_containers() {
              printf 'unhealthy novu_worker_1 Up 3 minutes (unhealthy)\\n'
            }
            _remote_health_check_podman_starting_containers() { :; }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """,
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("[health-check] UNHEALTHY Podman containers after deploy:", result.stderr)
        self.assertIn("unhealthy novu_worker_1 Up 3 minutes (unhealthy)", result.stderr)
        self.assertIn("FAILED — service failures detected after deploy", result.stderr)

    def test_remote_health_check_treats_unhealthy_podman_as_settling_during_transitions(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "list-units --state=activating,deactivating,reloading --type=service --no-legend --plain")
                  printf 'abird-novu.service loaded activating start start podman: abird: novu\\n'
                  ;;
              esac
            }
            _remote_managed_user_names() { :; }
            _remote_health_check_held_user_units() { :; }
            _remote_health_check_podman_unhealthy_containers() {
              printf 'unhealthy novu_worker_1 Up 3 minutes (unhealthy)\\n'
            }
            _remote_health_check_podman_starting_containers() { :; }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """,
        )

        self.assertEqual(["rc:2"], result.stdout.splitlines())
        self.assertIn("[health-check] deployment work still settling:", result.stderr)
        self.assertIn("abird-novu.service loaded activating start start podman: abird: novu", result.stderr)
        self.assertIn("unhealthy novu_worker_1 Up 3 minutes (unhealthy)", result.stderr)
        self.assertNotIn("FAILED — service failures detected after deploy", result.stderr)

    def test_remote_health_check_reports_active_rootless_mutation_markers(self):
        runtime_dir = self.work_dir / "run-user-1000"
        marker_dir = runtime_dir / "podman-compose/rootless-mutations"
        marker_dir.mkdir(parents=True)
        marker = marker_dir / "abird-novu"

        result = self.run_script(
            f"""
            init_vars
            cat > {marker} <<EOF_MARKER
            pid=$$
            service=abird-novu
            reason=compose up
            startedAt=123
            EOF_MARKER
            _remote_health_check_rootless_mutations {runtime_dir}
            """,
        )

        self.assertIn("rootless-mutation abird-novu pid=", result.stdout)
        self.assertIn("reason=compose up startedAt=123", result.stdout)

    def test_remote_health_check_waits_for_inactive_unit_with_queued_start_job(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\n'; }
            _remote_health_check_expected_user_units() { printf 'abird-zulip.service\n'; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user list-jobs"*)
                  printf '42 abird-zulip.service start waiting\n'
                  ;;
                *"systemctl --user show"*)
                  printf '%s\n' \
                    'LoadState=loaded' \
                    'ActiveState=inactive' \
                    'SubState=dead' \
                    'NeedDaemonReload=no'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:2"], result.stdout.splitlines())
        self.assertIn("[user abird expected units queued for start]", result.stderr)
        self.assertIn(
            "abird-zulip.service loaded inactive dead id=42 type=start state=waiting",
            result.stderr,
        )
        self.assertNotIn("FAILED declared managed user units", result.stderr)

    def test_remote_health_check_converges_runtime_before_sampling_unit_state(self):
        marker = self.work_dir / "runtime-converged"
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\n'; }
            _remote_health_check_held_user_units() { :; }
            _remote_health_check_deferred_resources() { :; }
            _remote_health_check_expected_user_units() { printf 'abird-zulip-ready.target\n'; }
            _remote_health_check_expected_runtime() {
              touch "$TEST_RUNTIME_CONVERGED"
            }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user show"*)
                  if [ -e "$TEST_RUNTIME_CONVERGED" ]; then
                    printf '%s\n' \
                      'LoadState=loaded' \
                      'ActiveState=active' \
                      'SubState=active' \
                      'NeedDaemonReload=no'
                  else
                    printf '%s\n' \
                      'LoadState=loaded' \
                      'ActiveState=inactive' \
                      'SubState=dead' \
                      'NeedDaemonReload=no'
                  fi
                  ;;
                *"systemctl --user list-units --failed"*)
                  [ -e "$TEST_RUNTIME_CONVERGED" ] || \
                    printf 'abird-zulip-verify.service loaded failed failed probe\n'
                  ;;
              esac
              return 0
            }

            _remote_post_switch_user_health_check_once '' test-host
            """,
            env={"TEST_RUNTIME_CONVERGED": str(marker)},
        )

        self.assertTrue(marker.is_file())
        self.assertIn("[health-check] ok", result.stderr)
        self.assertNotIn("FAILED", result.stderr)

    def test_remote_health_check_rejects_inactive_unit_without_own_start_job(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\n'; }
            _remote_health_check_expected_user_units() { printf 'abird-zulip.service\n'; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user list-jobs"*)
                  printf '41 abird-novu.service start running\n'
                  ;;
                *"systemctl --user show"*)
                  printf '%s\n' \
                    'LoadState=loaded' \
                    'ActiveState=inactive' \
                    'SubState=dead' \
                    'NeedDaemonReload=no'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("unit=abird-zulip.service", result.stderr)
        self.assertIn("state=inactive/dead", result.stderr)
        self.assertIn("job=none", result.stderr)
        self.assertIn("FAILED — service failures detected", result.stderr)

    def test_remote_health_check_rejects_inactive_declared_autostart_unit(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\\n'; }
            _remote_health_check_expected_user_units() { printf 'abird-zulip.service\\n'; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() {
              case "$*" in
                *"systemctl --user show"*)
                  printf '%s\\n' \
                    'LoadState=loaded' \
                    'ActiveState=inactive' \
                    'SubState=dead' \
                    'NeedDaemonReload=yes'
                  ;;
              esac
              return 0
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """
        )

        self.assertEqual(["rc:3"], result.stdout.splitlines())
        self.assertIn("[health-check] FAILED declared managed user units:", result.stderr)
        self.assertIn("unit=abird-zulip.service", result.stderr)
        self.assertIn("state=inactive/dead", result.stderr)
        self.assertIn("need-daemon-reload=yes", result.stderr)
        self.assertIn("rollback-eligible host failures detected", result.stderr)

    def test_remote_health_check_fails_closed_when_declaration_query_fails(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\\n'; }
            _remote_health_check_expected_user_units() { return 1; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """
        )

        self.assertEqual(["rc:3"], result.stdout.splitlines())
        self.assertIn("user=abird declaration-query=failed", result.stderr)
        self.assertIn("FAILED — rollback-eligible host failures detected after deploy", result.stderr)

    def test_remote_health_check_rejects_missing_expected_compose_runtime(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\\n'; }
            _remote_health_check_expected_user_units() { :; }
            _remote_health_check_expected_runtime() {
              printf 'missing service=abird-penpot compose-service=backend\\n'
            }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            setpriv() { return 0; }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """,
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("[user abird expected compose runtime]", result.stderr)
        self.assertIn(
            "missing service=abird-penpot compose-service=backend", result.stderr
        )

    def test_remote_health_check_treats_unhealthy_podman_as_settling_during_rootless_mutation(self):
        result = self.run_script(
            """
            init_vars
            systemctl() {
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }
            id() {
              case "$*" in
                "-u abird"|"-g abird") printf '1000\\n'; return 0 ;;
              esac
              command id "$@"
            }
            getent() {
              case "$*" in
                "passwd abird") printf 'abird:x:1000:1000::/home/abird:/bin/bash\\n'; return 0 ;;
              esac
              command getent "$@"
            }
            _remote_managed_user_names() { printf 'abird\\n'; }
            _remote_health_check_expected_user_units() { :; }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() {
              printf 'rootless-mutation abird-novu pid=123 reason=compose up startedAt=456\\n'
            }
            setpriv() {
              case "$*" in
                *"podman ps --filter health=unhealthy"*)
                  printf 'unhealthy novu_worker_1 Up 3 minutes (unhealthy)\\n'
                  return 0
                  ;;
              esac
              while [ "$#" -gt 0 ]; do
                case "$1" in
                  --reuid=*|--regid=*|--init-groups) shift ;;
                  env) shift; command env "$@"; return $? ;;
                  *) shift ;;
                esac
              done
            }

            set +e
            _remote_post_switch_user_health_check_once '' test-host
            rc=$?
            set -e
            printf 'rc:%s\\n' "$rc"
            """,
        )

        self.assertEqual(["rc:2"], result.stdout.splitlines())
        self.assertIn("[health-check] deployment work still settling:", result.stderr)
        self.assertIn("[user abird rootless podman mutations]", result.stderr)
        self.assertIn("rootless-mutation abird-novu pid=", result.stderr)
        self.assertIn("unhealthy novu_worker_1 Up 3 minutes (unhealthy)", result.stderr)
        self.assertNotIn("FAILED — service failures detected after deploy", result.stderr)

    def test_remote_health_check_reports_transitional_compose_services(self):
        result = self.run_script(
            """
            cat <<'EOF_UNITS' | _remote_health_check_unit_rows settling system
            abird-nginx.service loaded activating start start podman: abird: nginx
            EOF_UNITS
            """,
        )

        self.assertEqual(
            [
                "abird-nginx.service loaded activating start start podman: abird: nginx",
            ],
            result.stdout.splitlines(),
        )

    def probe_advisory_units(
        self, *, user="reader", failed="", settling="", system_failed="", system_settling="",
        expected="", held="", inventory="", reload="no",
    ):
        return self.run_script(
            r"""
            id() { echo 1000; }
            getent() { echo 'reader:x:1000:1000::/home/reader:/bin/sh'; }
            _remote_managed_user_names() { echo "$TEST_USER"; }
            _remote_health_check_expected_user_units() { echo "$EXPECTED"; }
            _remote_health_check_held_user_units() {
              if [[ -n "$HELD" ]]; then printf '%s\t%s\n' "$TEST_USER" "$HELD"; fi
            }
            _remote_health_check_user_unit_state() {
              if [[ $4 != "$EXPECTED" && $4 != "$HELD" ]]; then echo "unexpected show: $4" >> "$UNEXPECTED"; fi
              printf '%s\n' LoadState=loaded "NeedDaemonReload=$RELOAD"
              if [[ -n "$SETTLING" ]]; then
                printf '%s\n' ActiveState=deactivating SubState=stop
              else
                printf '%s\n' ActiveState=failed SubState=failed
              fi
            }
            _remote_health_check_expected_runtime() { :; }
            _remote_health_check_podman_unhealthy_containers() { :; }
            _remote_health_check_podman_starting_containers() { :; }
            _remote_health_check_rootless_mutations() { :; }
            systemctl() {
              case "$*" in
                'list-units --failed '*) sample SYSTEM_FAILED ;;
                'list-units --state='*) sample SYSTEM_SETTLING ;;
                'is-active --quiet '*) : ;;
                *) echo "unexpected systemctl: $*" >> "$UNEXPECTED" ;;
              esac
            }
            setpriv() {
              case "$*" in
                *'systemctl --user list-units --failed '*) sample FAILED ;;
                *'systemctl --user list-units --state='*) sample SETTLING ;;
                *'systemctl --user show --property=Environment --value index.service')
                  echo NIXBOT_TIMEOUT_READY_SECONDS=7200 ;;
                *'systemctl --user show --property=Environment --value '*)
                  echo NIXBOT_TIMEOUT_READY_SECONDS=60 ;;
                *'systemctl --user list-jobs '*|*'podman ps --filter health='*) : ;;
                *) echo "unexpected setpriv: $*" >> "$UNEXPECTED" ;;
              esac
            }
            sample() { echo "$1" >> "$UNEXPECTED.polls"; printf '%s\n' "${!1}"; }
            : > "$UNEXPECTED.polls"
            rc=0
            _remote_post_switch_user_health_check_once "$INVENTORY" test-host || rc=$?
            [[ $(sort "$UNEXPECTED.polls") == $'FAILED\nSETTLING\nSYSTEM_FAILED\nSYSTEM_SETTLING' ]]
            if [[ -e "$UNEXPECTED" ]]; then cat "$UNEXPECTED" >&2; exit 1; fi
            printf 'rc:%s max:%s count:%s\n' "$rc" "$NIXBOT_HEALTH_SETTLING_TIMEOUT_SECONDS" \
              "$NIXBOT_HEALTH_SETTLING_TIMEOUT_UNIT_COUNT"
            """,
            env={
                "TEST_USER": user, "FAILED": failed, "SETTLING": settling,
                "SYSTEM_FAILED": system_failed, "SYSTEM_SETTLING": system_settling,
                "EXPECTED": expected, "HELD": held, "INVENTORY": inventory, "RELOAD": reload,
                "UNEXPECTED": str(self.work_dir / "unexpected-commands"),
            },
        )

    def test_advisory_rollout_health_warns_only_for_observed_states(self):
        markers = self.advisory_units / "reader"
        markers.mkdir(parents=True)
        for unit in ("refresh.service", "index.service"):
            (markers / unit).touch()
        failed = "refresh.service loaded failed failed Private description"
        for state in ("activating", "deactivating", "reloading"):
            settling = f"index.service loaded {state} start Private description"
            result = self.probe_advisory_units(failed=failed, settling=settling)
            self.assertEqual("rc:0 max:0 count:0\n", result.stdout, result.stderr)
            for unit, observed in [("refresh", "failed"), ("index", state)]:
                self.assertIn(f"warning: advisory user=reader unit={unit}.service state={observed}", result.stderr)
            self.assertNotIn("Private description", result.stderr)
            self.assertIn("[health-check] ok", result.stderr)

        for ordinary_state in ("", "active", "inactive"):
            row = f"index.service loaded {ordinary_state} idle" if ordinary_state else ""
            result = self.probe_advisory_units(settling=row)
            self.assertEqual("rc:0 max:0 count:0\n", result.stdout, result.stderr)
            self.assertNotIn("warning:", result.stderr)

        ordinary = "index-next.service loaded activating start Gating work"
        mixed = self.probe_advisory_units(failed=failed, settling=f"{settling}\n{ordinary}\n{ordinary}")
        self.assertEqual("rc:2 max:60 count:1\n", mixed.stdout, mixed.stderr)
        self.assertIn(f"[user reader units still settling]\n{ordinary}", mixed.stderr)

    def test_advisory_rollout_health_preserves_expected_and_held_precedence(self):
        unit = "refresh.service"
        for mode in ("advisory", "ignore"):
            marker = self.policy_root / mode / "user/reader" / unit
            marker.parent.mkdir(parents=True)
            marker.touch()
            for declaration, failure in [("expected", "declared managed"), ("held", "durable held")]:
                with self.subTest(mode=mode, declaration=declaration):
                    for reload, rc in (("no", 1), ("yes", 3)):
                        result = self.probe_advisory_units(
                            failed=f"{unit} loaded failed failed", reload=reload, **{declaration: unit}
                        )
                        self.assertEqual(f"rc:{rc} max:0 count:0\n", result.stdout, result.stderr)
                        self.assertIn(f"FAILED {failure} user units", result.stderr)
                        self.assertIn(f"FAILED units for user reader:\n{unit}", result.stderr)
                        self.assertNotIn("warning: advisory", result.stderr)
                        self.assertNotIn("ignored by", result.stderr)

                    result = self.probe_advisory_units(
                        settling=f"{unit} loaded deactivating stop", **{declaration: unit}
                    )
                    self.assertEqual("rc:2 max:60 count:1\n", result.stdout, result.stderr)
                    self.assertNotIn("warning: advisory", result.stderr)
            marker.unlink()

    def test_advisory_rollout_health_requires_exact_user_service_marker(self):
        markers = self.advisory_units / "reader"
        markers.mkdir(parents=True)
        for name in ("index.service", "*.service", "index@.service", "index.timer", "index.path"):
            (markers / name).touch()
        (markers / "directory.service").mkdir()
        for user, unit, scope in [
            ("other", "index.service", "user"), ("reader", "index.service", "system"),
            ("reader", "index-next.service", "user"), ("reader", "directory.service", "user"),
            ("reader", "index.timer", "user"), ("reader", "index.path", "user"),
            ("reader", "*.service", "user"), ("reader", "index@.service", "user"),
            ("reader/../reader", "index.service", "user"),
        ]:
            with self.subTest(user=user, unit=unit, scope=scope):
                row = f"{unit} loaded failed failed"
                if scope == "system":
                    result = self.probe_advisory_units(user=user, system_failed=row)
                    header = "FAILED system units:"
                else:
                    result = self.probe_advisory_units(user=user, failed=row)
                    header = f"FAILED units for user {user}:"
                self.assertEqual("rc:1 max:0 count:0\n", result.stdout, result.stderr)
                self.assertIn(f"{header}\n{row}", result.stderr)
                self.assertNotIn("warning: advisory", result.stderr)

    def test_advisory_rollout_health_final_workflow_summary(self):
        markers = self.advisory_units / "reader"
        markers.mkdir(parents=True)
        index = r"index@news\x2ddaily.service"
        for unit in ("refresh.service", index):
            (markers / unit).touch()
        malformed = "\n".join(f"[health-check] warning: advisory {fields}" for fields in (
            "user=app\x1b[31mPRIVATE unit=index.service state=failed",
            "user=reader unit=PRIVATE\x07.service state=failed",
            r"user=reader unit=PRIVATE\q.service state=failed",
            "user=reader unit=PRIVATE@.service state=failed",
            "user=reader unit=PRIVATE.service state=idle",
            "user=reader unit=index.service state=failed PRIVATE",
            "scope=other unit=index.service state=failed",
            "scope=system unit=PRIVATE@.service state=failed",
        ))
        system = self.policy_root / "advisory/system"
        system.mkdir(parents=True)
        (system / index).touch()
        for scope in ("system", "user/reader"):
            ignore = self.policy_root / "ignore" / scope
            ignore.mkdir(parents=True)
            (ignore / "vendor.service").touch()
        for mode, colored in (("advisory", False), ("advisory", True), ("mixed", True),
                              ("activation", True), ("quiet", False), ("ignored", True), ("inventory", True)):
            with self.subTest(mode=mode, colored=colored):
                warns = mode in ("advisory", "mixed", "activation")
                transition = f"{index} loaded activating start PRIVATE" if warns else ""
                ignored = "vendor.service loaded failed failed" if mode in ("ignored", "inventory") else ""
                if mode == "inventory":
                    (self.policy_root / "ignore/system/vendor.service").unlink()
                probe = self.probe_advisory_units(
                    failed="refresh.service loaded failed failed PRIVATE" if warns else ignored,
                    settling=transition, system_settling=transition,
                    system_failed="fatal.service loaded failed failed PRIVATE" if mode == "mixed" else ignored,
                    inventory="vendor.service" if mode == "inventory" else index,
                )
                rc = int(mode == "mixed")
                self.assertEqual(f"rc:{rc} max:0 count:0\n", probe.stdout, probe.stderr)
                result = self.run_script(
                    r"""
                    init_vars
                    ACTION=deploy HOST_ACTION=deploy BUILD_STRATEGY_REQUEST=nix BUILD_HOST=local
                    LOG_FORMAT=plain NIXBOT_FORCE_COLOR="$COLOR" NO_COLOR=1 SKIP_HOST_LOCAL_ACTION_LOCK=1
                    RUNTIME_WORK_DIR="$WORK/run" NIXBOT_DIAG_KEEP_ROOT="$WORK/kept"
                    VERIFY_AFTER_DEPLOY=1 ROLLBACK_ON_FAILURE=0 NIXBOT_VERIFY_JOBS="$JOBS"
                    prepare_run_context() { printf -v "$1" '%s' '["app","db"]'; }
                    log_run_context() { :; }
                    selected_host_levels_json() { echo '[["app","db"]]'; }
                    prepare_build_plan() { :; }
                    run_build_phase() { local -n built="$7"; built=(app db); }
                    run_snapshot_phase() { :; }
                    run_acquire_phase() { local -n acquired="$9"; acquired=(app db); }
                    validate_acquired_candidate_records() { :; }
                    release_acquired_candidates() { :; }
                    run_deploy_phase() {
                      local -n deployed="${10}" failed="${12}"
                      if [[ $MODE == activation ]]; then deployed=(app); failed=(db); return 1; fi
                      deployed=(app db)
                    }
                    health_check_ignored_failed_system_units_for() { :; }
                    run_prepared_post_switch_health_check() {
                      printf '%s\n' "$SAMPLE" "$SAMPLE" "${SAMPLE//state=activating/state=reloading}" "$MALFORMED" >&2
                      return "$PROBE_RC"
                    }
                    run_requested_action
                    """,
                    env={"WORK": str(self.work_dir / f"{mode}-{colored}"), "SAMPLE": probe.stderr,
                         "PROBE_RC": str(rc), "JOBS": "2" if mode == "mixed" else "1",
                         "COLOR": str(int(colored)), "MALFORMED": malformed, "MODE": mode},
                    check=False,
                )
                self.assertEqual(int(mode in ("mixed", "activation")), result.returncode, result.stderr)
                live, summary = result.stderr.split("Phase: Summary")
                self.assertNotIn("PRIVATE", summary)
                yellow, reset = ("\x1b[38;5;178m", "\x1b[0m") if colored else ("", "")
                if not colored:
                    self.assertNotIn("\x1b", summary)
                if not warns:
                    self.assertNotIn("warnings:", summary)
                    green = "\x1b[32m" if colored else ""
                    self.assertIn(f"Result: {green}success{reset}\n", summary)
                    if ignored:
                        system_diagnostic = (
                            "ignored-failed-system" if mode == "inventory" else "ignored by rollout policy: scope=system"
                        )
                        for diagnostic in (system_diagnostic, "ignored by rollout policy: user=reader"):
                            self.assertIn(f"[health-check] {diagnostic} unit=vendor.service", live)
                        for line in live.splitlines():
                            if "ignored-failed-" in line or "ignored by" in line:
                                self.assertNotRegex(line, r"\x1b\[(31|38;5;178)m\[health-check\]")
                    continue
                self.assertEqual(1, summary.count("Advisory rollout health warnings:"), summary)
                hosts = ("app",) if mode == "activation" else ("app", "db")
                observations = [("user=reader", "refresh.service", "failed")]
                observations += [(scope, index, state) for scope in ("user=reader", "scope=system")
                                 for state in ("activating", "reloading")]
                for scope, unit, state in observations:
                    event = f"{scope} unit={unit} state={state}"
                    self.assertEqual(len(hosts), live.count(f"{yellow}[health-check] warning: advisory {event}{reset}"))
                    for host in hosts:
                        self.assertEqual(1, summary.count(f"{yellow}  - {host}: {event}{reset}"))
                if mode in ("mixed", "activation"):
                    self.assertIn("FAIL (health)" if mode == "mixed" else "FAIL (deploy)", summary)
                    self.assertIn(f"Result: \x1b[31mfailure{reset}", summary)
                else:
                    self.assertNotIn("FAIL", summary)
                    self.assertIn(f"Result: {yellow}success with warnings{reset}", summary)

    def test_remote_health_check_ignores_only_baseline_timer_units(self):
        # Ignore and conflicting markers both use normal timer baseline semantics.
        for mode in (None, "ignore", "advisory"):
            if mode:
                marker = self.policy_root / mode / "system/fstrim.service"
                marker.parent.mkdir(parents=True)
                marker.touch()
            result = self.run_script(
                """
                NIXBOT_HEALTH_BASELINE_TIMER_UNITS=fstrim.service
                cat <<'EOF_UNITS' | _remote_health_check_unit_rows settling system
                fstrim.service loaded activating start start Discard unused blocks
                nix-gc.service loaded activating start start Delete old store paths
                EOF_UNITS
                """,
            )
            self.assertEqual(
                ["nix-gc.service loaded activating start start Delete old store paths"],
                result.stdout.splitlines(),
            )
            self.assertNotIn("warning: advisory", result.stderr)

    def test_remote_health_check_reports_failed_compose_services(self):
        result = self.run_script(
            """
            cat <<'EOF_UNITS' | _remote_health_check_unit_rows failed system
            abird-nginx.service loaded failed failed podman: abird: nginx
            EOF_UNITS
            """,
        )

        self.assertIn("abird-nginx.service loaded failed failed", result.stdout)

        # A transient Podman execution is reconciled against container health, not its marker.
        for mode in ("advisory", "ignore"):
            for scope in ("system", "user/reader"):
                marker = self.policy_root / mode / scope / "probe.service"
                marker.parent.mkdir(parents=True)
                marker.touch()
            failed = "probe.service loaded failed failed [systemd-run] podman healthcheck run example"
            settling = failed.replace("failed failed", "activating start")
            sample = self.probe_advisory_units(
                failed=failed, settling=settling, system_failed=failed, system_settling=settling
            )
            self.assertEqual("rc:0 max:0 count:0\n", sample.stdout, sample.stderr)
            self.assertEqual(2, sample.stderr.count("checking current container health:"))
            self.assertNotIn("warning: advisory", sample.stderr)
            self.assertNotIn("ignored by", sample.stderr)
            for scope in ("system", "user/reader"):
                (self.policy_root / mode / scope / "probe.service").unlink()

    def test_remote_health_check_system_unit_policy_matches_exact_names(self):
        unit = r"vendor@a\x2db.service"
        failure = f"{unit} loaded failed failed"
        similar = "vendor@a-b.service loaded failed failed"
        transition = f"{unit} loaded activating start"
        marker = self.policy_root / "ignore/system" / unit
        marker.parent.mkdir(parents=True)
        # Host policy and the equivalent generation marker have identical outcomes.
        for sample, rc in ((dict(system_failed=failure), 0),
                           (dict(system_failed=f"{failure}\n{similar}"), 1),
                           (dict(failed=failure), 1), (dict(system_settling=transition), 2)):
            with self.subTest(sample=sample):
                legacy = self.probe_advisory_units(inventory=unit, **sample)
                self.assertEqual(f"rc:{rc} max:0 count:0\n", legacy.stdout, legacy.stderr)
                marker.touch()
                explicit = self.probe_advisory_units(**sample)
                self.assertEqual(legacy.stdout, explicit.stdout)
                host_log = f"[health-check] failed system units ignored by host policy:\n{failure}"
                marker_log = f"[health-check] ignored by rollout policy: scope=system unit={unit} state=failed"
                self.assertEqual(legacy.stderr.replace(host_log, marker_log), explicit.stderr)
                self.assertNotIn("host policy", explicit.stderr)
                marker.unlink()
        advisory = self.policy_root / "advisory/system" / unit
        advisory.parent.mkdir(parents=True)
        advisory.touch()
        result = self.probe_advisory_units(inventory=unit, system_failed=failure)
        self.assertEqual("rc:0 max:0 count:0\n", result.stdout, result.stderr)
        self.assertIn(f"warning: advisory scope=system unit={unit} state=failed", result.stderr)
        self.assertNotIn("ignored by", result.stderr)
        marker.touch()
        conflict = self.probe_advisory_units(
            inventory=f"{unit}\nvendor@a-b.service", system_failed=f"{failure}\n{similar}"
        )
        self.assertEqual("rc:1 max:0 count:0\n", conflict.stdout, conflict.stderr)
        self.assertIn(f"FAILED system units:\n{failure}\n[health-check]", conflict.stderr)
        self.assertIn(f"ignored by host policy:\n{similar}\n", conflict.stderr)
        self.assertNotIn("ignored by rollout policy", conflict.stderr)
        self.assertNotIn("warning: advisory", conflict.stderr)
        # An idle conflict is not a host error; the same name in another scope is independent.
        user_ignore = self.policy_root / "ignore/user/reader" / unit
        user_ignore.parent.mkdir(parents=True)
        user_ignore.touch()
        scoped = self.probe_advisory_units(inventory=unit, failed=failure, settling=transition)
        self.assertEqual("rc:2 max:60 count:1\n", scoped.stdout, scoped.stderr)
        self.assertIn(f"ignored by rollout policy: user=reader unit={unit} state=failed", scoped.stderr)
        self.assertNotIn("conflicting rollout markers", scoped.stderr)
        self.assertNotIn("warning: advisory", scoped.stderr)
        user_advisory = self.advisory_units / "reader" / unit
        user_advisory.parent.mkdir(parents=True)
        user_advisory.touch()
        for settled in ("", f"{unit} loaded active running", f"{unit} loaded inactive dead"):
            idle = self.probe_advisory_units(inventory=unit, settling=settled, system_settling=settled)
            self.assertEqual("rc:0 max:0 count:0\n", idle.stdout, idle.stderr)
            self.assertEqual("[health-check] ok\n", idle.stderr)
        scoped = self.probe_advisory_units(failed=failure)
        self.assertEqual("rc:1 max:0 count:0\n", scoped.stdout, scoped.stderr)
        self.assertIn(f"FAILED units for user reader:\n{failure}", scoped.stderr)

    def test_remote_health_check_reports_but_accepts_policy_ignored_system_unit(self):
        ignored_unit = "systemd-backlight@backlight:nvidia_wmi_ec_backlight.service"
        result = self.run_script(
            f"""
            init_vars
            systemctl() {{
              case "$*" in
                "list-units --failed --no-legend --plain")
                  printf '{ignored_unit} loaded failed failed NVIDIA WMI backlight\n'
                  ;;
              esac
            }}
            _remote_managed_user_names() {{ :; }}
            _remote_health_check_held_user_units() {{ :; }}
            _remote_health_check_deferred_resources() {{ :; }}
            _remote_health_check_podman_unhealthy_containers() {{ :; }}
            _remote_health_check_podman_starting_containers() {{ :; }}

            _remote_post_switch_user_health_check_once '{ignored_unit}' test-host
            """
        )

        self.assertIn("[health-check] failed system units ignored by host policy:", result.stderr)
        self.assertIn(ignored_unit, result.stderr)
        self.assertIn("[health-check] ok", result.stderr)
        self.assertNotIn("FAILED", result.stderr)

    def test_remote_health_check_policy_does_not_hide_similarly_named_unit(self):
        ignored_unit = "systemd-backlight@backlight:nvidia_wmi_ec_backlight.service"
        similar_unit = "systemd-backlight@backlight:nvidia_wmi_ec_backlight-similar.service"
        result = self.run_script(
            f"""
            init_vars
            systemctl() {{
              case "$*" in
                "list-units --failed --no-legend --plain")
                  printf '%s\n' \\
                    '{ignored_unit} loaded failed failed NVIDIA WMI backlight' \\
                    '{similar_unit} loaded failed failed Similar unit'
                  ;;
              esac
            }}
            _remote_managed_user_names() {{ :; }}
            _remote_health_check_held_user_units() {{ :; }}
            _remote_health_check_deferred_resources() {{ :; }}
            _remote_health_check_podman_unhealthy_containers() {{ :; }}
            _remote_health_check_podman_starting_containers() {{ :; }}

            set +e
            _remote_post_switch_user_health_check_once '{ignored_unit}' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("[health-check] failed system units ignored by host policy:", result.stderr)
        self.assertIn("[health-check] FAILED system units:", result.stderr)
        self.assertIn(similar_unit, result.stderr)

    def test_remote_health_check_system_unit_policy_does_not_apply_to_user_units(self):
        ignored_unit = "systemd-backlight@backlight:nvidia_wmi_ec_backlight.service"
        result = self.run_script(
            f"""
            init_vars
            systemctl() {{
              case "$*" in
                "is-active --quiet user@1000.service") return 0 ;;
              esac
              return 0
            }}
            id() {{
              case "$*" in
                "-u pvl"|"-g pvl") printf '1000\n'; return 0 ;;
              esac
              command id "$@"
            }}
            getent() {{
              case "$*" in
                "passwd pvl") printf 'pvl:x:1000:1000::/home/pvl:/bin/bash\n'; return 0 ;;
              esac
              command getent "$@"
            }}
            setpriv() {{
              case "$*" in
                *"systemctl --user list-units --failed"*)
                  printf '{ignored_unit} loaded failed failed User backlight unit\n'
                  ;;
              esac
              return 0
            }}
            _remote_managed_user_names() {{ printf 'pvl\n'; }}
            _remote_health_check_held_user_units() {{ :; }}
            _remote_health_check_deferred_resources() {{ :; }}
            _remote_health_check_expected_user_units() {{ :; }}
            _remote_health_check_expected_runtime() {{ :; }}
            _remote_health_check_podman_unhealthy_containers() {{ :; }}
            _remote_health_check_podman_starting_containers() {{ :; }}
            _remote_health_check_rootless_mutations() {{ :; }}

            set +e
            _remote_post_switch_user_health_check_once '{ignored_unit}' test-host
            rc=$?
            set -e
            printf 'rc:%s\n' "$rc"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn("[health-check] FAILED units for user pvl:", result.stderr)
        self.assertIn(ignored_unit, result.stderr)

    def test_health_check_ignored_failed_system_units_reject_invalid_inventory(self):
        invalid_values = [
            "null",
            '"not-a-list"',
            '[""]',
            '["unit with whitespace.service"]',
            '["duplicate.service", "duplicate.service"]',
        ]

        for invalid_value in invalid_values:
            with self.subTest(invalid_value=invalid_value):
                result = self.run_script(
                    f"""
                    init_vars
                    NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
                    config_json='{{
                      "hosts": {{
                        "app": {{
                          "healthCheck": {{
                            "ignore": {invalid_value}
                          }}
                        }}
                      }},
                      "config": {{}}
                    }}'
                    init_deploy_settings "$config_json"
                    """,
                    check=False,
                )

                self.assertNotEqual(0, result.returncode)
                self.assertIn(
                    "hosts[].healthCheck.ignore must be a unique list",
                    result.stderr,
                )

        result = self.run_script(
            f"""
            init_vars
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            init_deploy_settings '{{
              "hosts": {{"app": {{"healthCheck": "not-an-object"}}}},
              "config": {{}}
            }}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn(
            "hosts[].healthCheck.ignore must be a unique list",
            result.stderr,
        )

        result = self.run_script(
            f"""
            init_vars
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            init_deploy_settings '{{
              "hosts": {{"app": {{"healthCheck": {{
                "ignoredFailedSystemUnits": []
              }}}}}},
              "config": {{}}
            }}'
            """,
            check=False,
        )

        self.assertNotEqual(0, result.returncode)
        self.assertIn("hosts[].healthCheck.ignore", result.stderr)

    def test_post_switch_health_command_preserves_multiple_ignored_unit_names(self):
        result = self.run_script(
            """
            build_post_switch_health_check_cmd $'one.service\ntwo.service' abird-zulip | tail -n 1
            """
        )

        self.assertEqual(
            r"_remote_post_switch_user_health_check $'one.service\ntwo.service' abird-zulip",
            result.stdout.strip(),
        )

    def test_pre_switch_preparation_repairs_managers_and_preserves_failed_units(self):
        result = self.run_script(
            """
            build_pre_switch_preparation_cmd
            """,
        )

        self.assertIn("loginctl list-users", result.stdout)
        self.assertIn('systemctl start "user@${uid}.service"', result.stdout)
        self.assertIn("manager=active bus=unreachable", result.stdout)
        self.assertIn("preserving failed user units", result.stdout)
        self.assertIn("systemctl reset-failed", result.stdout)
        self.assertNotIn("systemctl --user reset-failed", result.stdout)

    def test_pre_switch_preparation_starts_inactive_logind_user_manager(self):
        result = self.run_script(
            """
            loginctl() { printf '1001 peter yes lingering\n'; }
            id() {
              [ "$1" = -g ] && [ "$2" = peter ] && printf '1001\n'
            }
            systemctl() {
              case "$*" in
                'is-active --quiet user@1001.service')
                  [ -e "$TEST_WORK_DIR/manager-active" ]
                  ;;
                'start user@1001.service')
                  printf 'start:%s\n' "$2"
                  touch "$TEST_WORK_DIR/manager-active" "$TEST_WORK_DIR/bus-ready"
                  ;;
                *) return 1 ;;
              esac
            }
            _remote_pre_switch_user_manager_bus_ready() {
              [ -e "$TEST_WORK_DIR/bus-ready" ]
            }
            _remote_pre_switch_repair_logind_user_managers
            """,
            env={"TEST_WORK_DIR": str(self.work_dir)},
        )

        self.assertEqual(["start:user@1001.service"], result.stdout.splitlines())
        self.assertIn(
            "[pre-switch] user=peter manager=inactive action=starting",
            result.stderr,
        )

    def test_pre_switch_preparation_does_not_restart_active_manager_without_bus(self):
        result = self.run_script(
            """
            loginctl() { printf '1001 peter yes lingering\n'; }
            id() {
              [ "$1" = -g ] && [ "$2" = peter ] && printf '1001\n'
            }
            systemctl() {
              case "$*" in
                'is-active --quiet user@1001.service') return 0 ;;
                restart*) printf 'unexpected-restart\n'; return 0 ;;
                *) return 1 ;;
              esac
            }
            sleep() { :; }
            _remote_pre_switch_user_manager_bus_ready() { return 1; }
            set +e
            _remote_pre_switch_repair_logind_user_managers
            printf 'rc:%s\n' "$?"
            """,
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertNotIn("unexpected-restart", result.stdout)
        self.assertIn("manager=active bus=unreachable", result.stderr)

    def test_primary_probe_retries_ssh_transport_and_clears_control_master(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_TRANSPORT_RETRY_ATTEMPTS=3
            NIXBOT_TRANSPORT_RETRY_DELAY_SECS=1
            sleep() { printf 'sleep:%s\n' "$1"; }
            clear_control_master_socket() { printf 'clear:%s:%s\n' "$1" "$2"; }
            attempts=0
            run_supervised_combined_capture() {
              local -n output_ref="$1"
              shift
              attempts=$((attempts + 1))
              printf 'probe:%s:%s\n' "$attempts" "$*"
              if [ "$attempts" -lt 2 ]; then
                output_ref='Connection reset by peer'
                return 255
              fi
              output_ref=''
              return 0
            }
            probe_primary_deploy_target app nixbot@10.0.0.5 -o BatchMode=yes
            printf 'attempts:%s output:%s\n' "$attempts" "$PRIMARY_PROBE_LAST_OUTPUT"
            """
        )

        self.assertEqual(
            [
                "probe:1:ssh -o BatchMode=yes nixbot@10.0.0.5 true",
                "clear:app:primary",
                "sleep:1",
                "probe:2:ssh -o BatchMode=yes nixbot@10.0.0.5 true",
                "attempts:2 output:",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn(
            "Primary connectivity probe for nixbot@10.0.0.5 transport unavailable; retrying (2/3) in 1s",
            result.stderr,
        )

    def test_parented_host_operation_retries_until_readiness_budget_is_exhausted_or_successful(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            NIXBOT_HOSTS_JSON='{{"app":{{"parent":"parent"}}}}'
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_STATE_LOCK_TIMEOUT=1
            ensure_tmp_dir
            sleep() {{ printf 'sleep:%s\n' "$1"; }}
            clear_control_master_socket() {{ printf 'clear:%s:%s\n' "$1" "$2"; }}
            attempts=0
            flaky_operation() {{
              attempts=$((attempts + 1))
              printf 'attempt:%s\n' "$attempts"
              [ "$attempts" -ge 3 ]
            }}
            run_host_operation_with_retry_budget app 'deploy transport preparation' 5 2 flaky_operation
            printf 'success-attempts:%s\n' "$attempts"

            attempts=0
            always_fails() {{
              attempts=$((attempts + 1))
              printf 'fail-attempt:%s\n' "$attempts"
              return 1
            }}
            set +e
            run_host_operation_with_retry_budget app 'deploy transport preparation' 3 2 always_fails
            printf 'failure-rc:%s attempts:%s\n' "$?" "$attempts"
            set -e
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual(
            [
                "clear:app:primary",
                "clear:app:bootstrap",
                "attempt:1",
                "sleep:2",
                "clear:app:primary",
                "clear:app:bootstrap",
                "attempt:2",
                "sleep:2",
                "clear:app:primary",
                "clear:app:bootstrap",
                "attempt:3",
                "success-attempts:3",
                "clear:app:primary",
                "clear:app:bootstrap",
                "fail-attempt:1",
                "sleep:2",
                "clear:app:primary",
                "clear:app:bootstrap",
                "fail-attempt:2",
                "failure-rc:1 attempts:2",
            ],
            lines,
        )
        self.assertIn("failed after parent barrier (parent); retrying in 2s", result.stderr)

    def test_sleep_for_retry_exits_early_when_cancel_was_requested(self):
        result = self.run_script(
            """
            init_vars
            sleep() { return 0; }
            NIXBOT_CANCEL_REQUESTED=1
            NIXBOT_CANCEL_EXIT_STATUS=130
            set +e
            sleep_for_retry_or_signal 5
            printf 'cancel-rc:%s\n' "$?"
            sleep() { return 143; }
            NIXBOT_CANCEL_REQUESTED=0
            sleep_for_retry_or_signal 5
            printf 'signal-rc:%s\n' "$?"
            set -e
            """
        )

        self.assertEqual(["cancel-rc:130", "signal-rc:143"], result.stdout.splitlines())

    def test_readiness_markers_persist_and_clear_primary_control_sockets(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            NIXBOT_STATE_LOCK_TIMEOUT=1
            ensure_tmp_dir
            clear_control_master_socket() {{ printf 'clear:%s:%s\n' "$1" "$2"; }}
            mark_bootstrap_ready app
            is_bootstrap_ready app && printf 'bootstrap-ready\n'
            mark_primary_ready app
            is_primary_ready app && printf 'primary-ready\n'
            clear_primary_ready app
            is_primary_ready app || printf 'primary-cleared\n'
            is_bootstrap_ready app && printf 'bootstrap-still-ready\n'
            """
        )

        self.assertEqual(
            [
                "bootstrap-ready",
                "primary-ready",
                "clear:app:primary",
                "clear:app:bootstrap",
                "primary-cleared",
                "bootstrap-still-ready",
            ],
            result.stdout.splitlines(),
        )

    def test_key_path_resolution_and_age_requirement_do_not_silently_accept_plain_keys(self):
        result = self.run_script(
            f"""
            init_vars
            mkdir -p {self.work_dir / "config"} {self.work_dir / "shared"}
            printf 'plain-key\n' >{self.work_dir / "plain-key"}
            printf 'config-key\n' >{self.work_dir / "config" / "deploy-key"}
            printf 'shared-key\n' >{self.work_dir / "shared" / "shared-key"}
            NIXBOT_CONFIG_DIR={self.work_dir / "config"}
            resolve_key_source_path ''
            resolve_key_source_path {self.work_dir / "plain-key"}
            resolve_key_source_path deploy-key
            resolve_key_source_path shared/shared-key
            resolve_key_source_path missing-key
            set +e
            resolve_runtime_key_file {self.work_dir / "plain-key"} 1 >{self.work_dir / "plain-key.out"}
            printf 'plain-age-rc:%s\n' "$?"
            set -e
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("", lines[0])
        self.assertEqual(str(self.work_dir / "plain-key"), lines[1])
        self.assertEqual(str(self.work_dir / "config" / "deploy-key"), lines[2])
        self.assertEqual(str(self.work_dir / "config" / "../shared/shared-key"), lines[3])
        self.assertEqual(str(self.work_dir / "config" / "../missing-key"), lines[4])
        self.assertEqual("plain-age-rc:1", lines[5])
        self.assertIn("Provided key path must point to an .age file", result.stderr)

    def test_managed_repo_reconciles_existing_origin_to_declared_url(self):
        repo = self.work_dir / "repo"
        result = self.run_script(
            f"""
            init_vars
            git init -q {repo}
            git -C {repo} remote add origin ssh://git@github.com/unrelated/repo
            REPO_ROOT={repo}
            REPO_URL=ssh://git@github.com/abird-ai/z
            reconcile_managed_repo_origin
            git -C {repo} remote get-url origin
            """
        )

        self.assertEqual(
            "ssh://git@github.com/abird-ai/z",
            result.stdout.strip(),
        )
        self.assertIn(
            "Reconciling managed repo origin with configured repo URL",
            result.stderr,
        )

    def test_managed_repo_adds_missing_origin_from_declared_url(self):
        repo = self.work_dir / "repo"
        result = self.run_script(
            f"""
            init_vars
            git init -q {repo}
            REPO_ROOT={repo}
            REPO_URL=ssh://git@github.com/abird-ai/z
            reconcile_managed_repo_origin
            git -C {repo} remote get-url origin
            """
        )

        self.assertEqual(
            "ssh://git@github.com/abird-ai/z",
            result.stdout.strip(),
        )
        self.assertIn("Adding configured origin to managed repo root", result.stderr)

    def test_managed_repo_without_declared_url_preserves_existing_origin(self):
        repo = self.work_dir / "repo"
        result = self.run_script(
            f"""
            init_vars
            git init -q {repo}
            git -C {repo} remote add origin ssh://git@example.test/existing
            REPO_ROOT={repo}
            REPO_URL=''
            reconcile_managed_repo_origin
            git -C {repo} remote get-url origin
            """
        )

        self.assertEqual(
            "ssh://git@example.test/existing",
            result.stdout.strip(),
        )
        self.assertEqual("", result.stderr)

    def test_repo_sync_refreshes_the_managed_mirror(self):
        remote = self.work_dir / "remote.git"
        seed = self.work_dir / "seed"
        mirror = self.work_dir / "mirror"
        result = self.run_script(
            f"""
            git init -q --bare {remote}
            git init -q {seed}
            git -C {seed} config user.name test
            git -C {seed} config user.email test@example.invalid
            git -C {seed} config commit.gpgsign false
            printf first >{seed}/state
            git -C {seed} add state
            git -C {seed} commit -qm first
            git -C {seed} remote add origin {remote}
            git -C {seed} push -q origin HEAD:master
            git -C {remote} symbolic-ref HEAD refs/heads/master

            export NIXBOT_REPO_URL={remote}
            export NIXBOT_REPO_PATH={mirror}
            init_vars
            first_revision="$(run_repo_sync_action)"

            printf second >{seed}/state
            git -C {seed} commit -qam second
            git -C {seed} push -q origin HEAD:master
            second_revision="$(run_repo_sync_action)"

            printf '%s\n%s\n%s\n' \
              "$first_revision" \
              "$second_revision" \
              "$(git -C {mirror} status --porcelain=v1 --untracked-files=all)"
            """,
            check=False,
        )

        self.assertEqual(0, result.returncode, result.stderr)

        first, second, status = result.stdout.splitlines()
        self.assertNotEqual(first, second)
        self.assertEqual("", status)

    def test_repo_ssh_command_uses_persistent_known_hosts_and_declared_identity(self):
        identity = self.work_dir / "repo-key"
        known_hosts = self.work_dir / "ssh" / "known_hosts-z"
        identity.write_text("test", encoding="utf-8")
        known_hosts.parent.mkdir()
        known_hosts.write_text("github.com test\n", encoding="utf-8")
        result = self.run_script(
            f"""
            export NIXBOT_REPO_KNOWN_HOSTS_FILE={known_hosts}
            init_vars
            REPO_SSH_KEY_PATHS={identity}
            build_repo_git_ssh_command_for_url ssh://git@github.com/abird-ai/z
            """,
        )

        self.assertIn(f"UserKnownHostsFile={known_hosts}", result.stdout)
        self.assertIn(f"-i {identity}", result.stdout)
        self.assertIn("StrictHostKeyChecking=yes", result.stdout)

    def test_repo_ssh_command_rejects_a_missing_declared_identity(self):
        result = self.run_script(
            f"""
            init_vars
            REPO_SSH_KEY_PATHS={self.work_dir / "missing-repo-key"}
            ensure_repo_known_hosts_file_for_url() {{ printf '/dev/null\n'; }}
            set +e
            build_repo_git_ssh_command_for_url ssh://git@github.com/abird-ai/z
            printf 'rc:%s\n' "$?"
            """,
        )

        self.assertEqual("rc:1", result.stdout.strip())
        self.assertIn(
            "Configured repository SSH identity does not exist",
            result.stderr,
        )

    def test_auth_config_normalizes_user_key_operator_and_proxy_contexts(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{
              "hosts": {{
                "app": {{
                  "target": "10.0.0.5",
                  "user": "deploy",
                  "key": "app-deploy.age",
                  "operatorUser": "ops",
                  "operatorKey": "/home/ops/.ssh/id_ed25519"
                }},
                "hop": {{
                  "target": "jump.example",
                  "operatorUser": "me",
                  "operatorKey": "/home/me/.ssh/id_ed25519"
                }},
                "via": {{
                  "target": "10.0.0.6",
                  "proxyJump": "hop"
                }}
              }},
              "config": {{
                "hostDefaults": {{
                  "user": "nixbot",
                  "key": "default-deploy.age",
                  "operatorUser": "pvl",
                  "operatorKey": "/home/pvl/.ssh/id_ed25519",
                  "ageIdentityKey": "default-age.age"
                }}
              }}
            }}'
            init_deploy_settings "$config_json" "" 0
            resolve_deploy_target app
            resolve_deploy_target via
            resolve_proxy_chain hop
            """
        )

        app, via, hop = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual("deploy", app["user"])
        self.assertEqual("app-deploy.age", app["keyPath"])
        self.assertEqual("ops", app["bootstrapUser"])
        self.assertEqual("/home/ops/.ssh/id_ed25519", app["bootstrapKeyPath"])
        self.assertEqual("app-deploy.age", app["bootstrapKey"])
        self.assertEqual("nixbot", via["user"])
        self.assertEqual("default-deploy.age", via["keyPath"])
        self.assertEqual("pvl", via["bootstrapUser"])
        self.assertEqual("me@jump.example", hop["connectTarget"])
        self.assertEqual("/home/me/.ssh/id_ed25519", hop["keyPath"])

    def test_auth_cli_operator_and_bootstrap_key_flags_override_config_defaults(self):
        result = self.run_script(
            f"""
            init_vars
            ACTION=deploy
            normalize_host_action
            parse_args \
              --user cli-deploy \
              --ssh-key cli-deploy.age \
              --operator-user cli-operator \
              --operator-key /cli/operator/key \
              --bootstrap-key cli-bootstrap.age
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{
              "hosts": {{"app": {{"target": "10.0.0.5"}}}},
              "config": {{
                "hostDefaults": {{
                  "user": "nixbot",
                  "key": "default-deploy.age",
                  "operatorUser": "pvl",
                  "operatorKey": "/home/pvl/.ssh/id_ed25519"
                }}
              }}
            }}'
            init_deploy_settings "$config_json" "" 0
            resolve_deploy_target app
            """
        )

        app = json.loads(result.stdout)
        self.assertEqual("cli-deploy", app["user"])
        self.assertEqual("cli-deploy.age", app["keyPath"])
        self.assertEqual("cli-operator", app["bootstrapUser"])
        self.assertEqual("/cli/operator/key", app["bootstrapKeyPath"])
        self.assertEqual("cli-bootstrap.age", app["bootstrapKey"])

    def test_auth_config_does_not_invent_default_operator_identity(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{
              "hosts": {{"app": {{"target": "10.0.0.5"}}}},
              "config": {{
                "hostDefaults": {{
                  "user": "nixbot",
                  "key": "default-deploy.age"
                }}
              }}
            }}'
            init_deploy_settings "$config_json" "" 0
            resolve_deploy_target app
            """
        )

        app = json.loads(result.stdout)
        self.assertEqual("nixbot", app["user"])
        self.assertEqual("default-deploy.age", app["keyPath"])
        self.assertEqual("default-deploy.age", app["bootstrapKey"])
        self.assertEqual("", app["bootstrapUser"])
        self.assertEqual("", app["bootstrapKeyPath"])

    def test_prepare_deploy_context_skips_bootstrap_fallback_without_operator_user(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{"hosts": {{"app": {{"target": "10.0.0.5"}}}}, "config": {{"hostDefaults": {{"user": "nixbot"}}}}}}'
            init_deploy_settings "$config_json" "" 0
            build_deploy_ssh_contexts() {{ return 0; }}
            ensure_primary_deploy_connectivity() {{
              PRIMARY_PROBE_LAST_OUTPUT='permission denied'
              return 1
            }}
            ensure_bootstrap_key_ready() {{
              printf 'unexpected-bootstrap\\n'
              return 0
            }}
            set +e
            prepare_deploy_context app
            printf 'rc:%s\\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertNotIn("unexpected-bootstrap", result.stdout)
        self.assertIn("no operatorUser configured, skipping bootstrap fallback for app", result.stderr)

    def test_prepare_deploy_context_forced_bootstrap_requires_operator_user(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            FORCE_BOOTSTRAP_PATH=1
            NIXBOT_CONFIG_PATH={self.work_dir / "nixbot.nix"}
            config_json='{{"hosts": {{"app": {{"target": "10.0.0.5"}}}}, "config": {{"hostDefaults": {{"user": "nixbot"}}}}}}'
            init_deploy_settings "$config_json" "" 0
            build_deploy_ssh_contexts() {{ return 0; }}
            set +e
            prepare_deploy_context app
            printf 'rc:%s\\n' "$?"
            """
        )

        self.assertEqual(["rc:1"], result.stdout.splitlines())
        self.assertIn(
            "--bootstrap requires operatorUser/operatorKey in hosts/nixbot.override.nix or --operator-user/--operator-key",
            result.stderr,
        )

    def test_auth_cli_conflicts_fail_fast(self):
        cli_result = self.run_script(
            """
            init_vars
            parse_args --user deploy --user legacy
            """,
            check=False,
        )
        self.assertNotEqual(0, cli_result.returncode)
        self.assertIn("Conflicting user overrides", cli_result.stderr)

    def test_bootstrap_check_uses_override_identity_without_leaking_deploy_identity(self):
        args_file = self.work_dir / "bootstrap-args.json"
        override_key = self.work_dir / "ci-check-key"
        result = self.run_script(
            f"""
            init_vars
            printf 'key\n' >{override_key}
            REMOTE_NIXBOT_DEPLOY_SCRIPT=/run/current-system/sw/bin/nixbot
            SHA=abc123
            NIXBOT_CONFIG_PATH=pkgs/tools/nixbot/config.json
            NIXBOT_CI_KEY_PATH_OVERRIDE={override_key}
            resolve_runtime_key_file() {{
              printf '%s\n' "$1"
            }}
            retry_transport_capture() {{
              local -n out_ref="$1"
              shift 3
              bash_args_to_json_array "$@" >{args_file}
              out_ref='ok'
              return 0
            }}
            check_bootstrap_via_forced_command app nixbot@10.0.0.5 -i deploy-key -o IdentitiesOnly=yes -o StrictHostKeyChecking=no
            """
        )

        self.assertIn("Bootstrap check validated remote nixbot access for app", result.stdout)
        args = json.loads(args_file.read_text(encoding="utf-8"))
        self.assertEqual("ssh", args[0])
        self.assertEqual(["-i", str(override_key), "-o", "IdentitiesOnly=yes"], args[1:5])
        self.assertNotIn("deploy-key", args)
        self.assertIn("-o", args)
        self.assertIn("StrictHostKeyChecking=no", args)
        target_index = args.index("nixbot@10.0.0.5")
        self.assertEqual(
            ["/run/current-system/sw/bin/nixbot", "check-bootstrap", "--sha", "abc123", "--hosts", "app", "--config", "pkgs/tools/nixbot/config.json"],
            args[target_index + 1 :],
        )

    def test_deploy_wave_completion_buckets_failures_and_rolls_back_failed_hosts(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_HOSTS_JSON='{{"ok":{{}},"skipped":{{}},"required":{{}},"optional":{{"deploy":"optional"}}}}'
            status_dir={self.work_dir / "status"}
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            printf '0\n' >"$status_dir/ok.rc"
            printf 'skip\n' >"$status_dir/skipped.rc"
            printf '1\n' >"$status_dir/required.rc"
            printf '1\n' >"$status_dir/optional.rc"
            success=()
            skipped=()
            failed=()
            host_deploy_reached_activation() {{ return 0; }}
            rollback_hosts_to_snapshots() {{
              local ok_hosts_name="$4"
              shift 5
              local -n ok_hosts_ref="$ok_hosts_name"
              local node=""
              for node in "$@"; do
                printf 'rollback:%s\n' "$node"
                ok_hosts_ref+=("$node")
              done
            }}
            set +e
            process_completed_deploy_wave_jobs \
              "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              success skipped failed \
              ok skipped optional required
            printf 'deploy-rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{success[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            bash_args_to_json_array "${{failed[@]}}"
            bash_args_to_json_array "${{OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS[@]}}"
            bash_args_to_json_array "${{DEPLOY_FAILED_ROLLBACK_OK_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("rollback:optional", lines[0])
        self.assertEqual("rollback:required", lines[1])
        self.assertEqual("deploy-rc:1", lines[2])
        self.assertEqual(["ok"], json.loads(lines[3]))
        self.assertEqual(["skipped"], json.loads(lines[4]))
        self.assertEqual(["required"], json.loads(lines[5]))
        self.assertEqual(["optional"], json.loads(lines[6]))
        self.assertEqual(["required"], json.loads(lines[7]))

    def test_phase_job_classification_fails_closed_when_status_is_missing(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_HOSTS_JSON='{{"required":{{}},"optional":{{"deploy":"optional"}}}}'
            status_dir={self.work_dir / "status"}
            mkdir -p "$status_dir"
            success=()
            skipped=()
            optional_failed=()
            required_failed=()
            classify_completed_deploy_jobs \
              "$status_dir" success skipped optional_failed required_failed \
              required optional
            bash_args_to_json_array "${{success[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            bash_args_to_json_array "${{optional_failed[@]}}"
            bash_args_to_json_array "${{required_failed[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual([], json.loads(lines[0]))
        self.assertEqual([], json.loads(lines[1]))
        self.assertEqual(["optional"], json.loads(lines[2]))
        self.assertEqual(["required"], json.loads(lines[3]))

    def test_snapshot_phase_records_every_wave_before_acquisition(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            snapshot_dir={self.work_dir / "snapshot"}
            snapshot_log_dir={self.work_dir / "snapshot-log"}
            snapshot_status_dir={self.work_dir / "snapshot-status"}
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir"
            level_groups=('["parent"]' '["child"]')
            skipped=()
            snapshot_failed=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 0; }}
            ensure_wave_snapshots() {{
              local target_dir="$1"
              shift 5
              local node=""
              for node in "$@"; do
                printf '/nix/store/%s-nixos-system-%s\n' "$node" "$node" >"$target_dir/$node.path"
                printf 'snapshot:%s\n' "$node"
              done
            }}
            run_snapshot_phase \
              "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              0 1 level_groups skipped snapshot_failed failed
            """
        )

        self.assertEqual(["snapshot:parent", "snapshot:child"], result.stdout.splitlines())

    def test_snapshot_parent_readiness_failure_is_attributed_to_snapshot(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            snapshot_dir={self.work_dir / "snapshot"}
            snapshot_log_dir={self.work_dir / "snapshot-log"}
            snapshot_status_dir={self.work_dir / "snapshot-status"}
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir"
            level_groups=('["app"]')
            skipped=()
            snapshot_failed=()
            deploy_failed=()
            ensure_deploy_wave_parent_readiness() {{ return 1; }}
            ensure_wave_snapshots() {{ printf 'unexpected-snapshot\n'; return 0; }}
            set +e
            run_snapshot_phase \
              "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              0 1 level_groups skipped snapshot_failed deploy_failed
            printf 'rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{snapshot_failed[@]}}"
            bash_args_to_json_array "${{deploy_failed[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("rc:1", lines[0])
        self.assertEqual(["app"], json.loads(lines[1]))
        self.assertEqual([], json.loads(lines[2]))
        self.assertNotIn("unexpected-snapshot", result.stdout)

    def test_acquire_phase_skips_hosts_already_at_snapshot_generation(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_IF_CHANGED=1
            FORCE_PREFIX_HOST_LOGS=1
            NIXBOT_HOSTS_JSON='{{"same":{{}},"changed":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            snapshot_log_dir={self.work_dir / "snapshot-log"}
            snapshot_status_dir={self.work_dir / "snapshot-status"}
            acquire_log_dir={self.work_dir / "acquire-log"}
            acquire_status_dir={self.work_dir / "acquire-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$candidate_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$snapshot_dir/same.path"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$build_out_dir/same.path"
            printf '/nix/store/old-nixos-system-changed-26.05\n' >"$snapshot_dir/changed.path"
            printf '/nix/store/new-nixos-system-changed-26.05\n' >"$build_out_dir/changed.path"
            level_groups=('["same","changed"]')
            acquired=()
            skipped=()
            snapshot_failed=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 0; }}
            run_acquire_job() {{
              printf 'acquire:%s\n' "$1"
              printf '%s\n' "$(cat "$2")" >"$4"
              write_status_file "$3" 0
            }}
            run_acquire_phase \
              0 1 "$snapshot_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$build_out_dir" "$candidate_dir" \
              level_groups acquired skipped failed
            bash_args_to_json_array "${{acquired[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            bash_args_to_json_array "${{failed[@]}}"
            printf 'same-status:%s\n' "$(cat "$acquire_status_dir/same.rc")"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("acquire:changed", lines[0])
        self.assertEqual(["changed"], json.loads(lines[1]))
        self.assertEqual(["same"], json.loads(lines[2]))
        self.assertEqual([], json.loads(lines[3]))
        self.assertEqual("same-status:skip", lines[4])
        self.assertIn("| same | skip deploy: gen up-to-date", result.stderr)
        self.assertNotIn("deploy skip (current generation already matches built output)", result.stderr)

    def test_acquire_phase_logs_when_entire_wave_is_skipped(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_IF_CHANGED=1
            NIXBOT_HOSTS_JSON='{{"same":{{}},"same2":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            snapshot_log_dir={self.work_dir / "snapshot-log"}
            snapshot_status_dir={self.work_dir / "snapshot-status"}
            acquire_log_dir={self.work_dir / "acquire-log"}
            acquire_status_dir={self.work_dir / "acquire-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$candidate_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$snapshot_dir/same.path"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$build_out_dir/same.path"
            printf '/nix/store/same2-nixos-system-same2-26.05\n' >"$snapshot_dir/same2.path"
            printf '/nix/store/same2-nixos-system-same2-26.05\n' >"$build_out_dir/same2.path"
            level_groups=('["same","same2"]')
            acquired=()
            skipped=()
            snapshot_failed=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ printf 'unexpected-readiness\n'; return 1; }}
            run_acquire_job() {{
              printf 'unexpected-acquire:%s\n' "$1"
              return 1
            }}
            run_acquire_phase \
              0 1 "$snapshot_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$build_out_dir" "$candidate_dir" \
              level_groups acquired skipped failed
            bash_args_to_json_array "${{acquired[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual([], json.loads(lines[0]))
        self.assertEqual(["same", "same2"], json.loads(lines[1]))
        self.assertNotIn("unexpected-acquire", result.stdout)
        self.assertNotIn("unexpected-readiness", result.stdout)
        self.assertIn("Skipping: No changed hosts", result.stderr)

    def test_acquire_parent_readiness_failure_prints_the_affected_hosts(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=0
            NIXBOT_IF_CHANGED=0
            NIXBOT_HOSTS_JSON='{{"app":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            acquire_log_dir={self.work_dir / "acquire-log"}
            acquire_status_dir={self.work_dir / "acquire-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            mkdir -p "$snapshot_dir" "$acquire_log_dir" "$acquire_status_dir" \
              "$candidate_dir" "$build_out_dir"
            printf '/nix/store/new-app\n' >"$build_out_dir/app.path"
            level_groups=('["app"]')
            acquired=()
            skipped=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 1; }}
            set +e
            run_acquire_phase \
              0 1 "$snapshot_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$build_out_dir" "$candidate_dir" \
              level_groups acquired skipped failed
            printf 'rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{failed[@]}}"
            """
        )

        self.assertEqual("rc:1", result.stdout.splitlines()[0])
        self.assertEqual(["app"], json.loads(result.stdout.splitlines()[1]))
        self.assertIn(
            "Acquire phase failed during parent readiness for 1 host(s):",
            result.stderr,
        )
        self.assertIn("  - app", result.stderr)

    def test_force_keeps_acquiring_snapshot_matched_hosts(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_IF_CHANGED=0
            NIXBOT_HOSTS_JSON='{{"same":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            snapshot_log_dir={self.work_dir / "snapshot-log"}
            snapshot_status_dir={self.work_dir / "snapshot-status"}
            acquire_log_dir={self.work_dir / "acquire-log"}
            acquire_status_dir={self.work_dir / "acquire-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$candidate_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$snapshot_dir/same.path"
            printf '/nix/store/same-nixos-system-same-26.05\n' >"$build_out_dir/same.path"
            level_groups=('["same"]')
            acquired=()
            skipped=()
            snapshot_failed=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 0; }}
            run_acquire_job() {{
              printf 'acquire:%s\n' "$1"
              printf '%s\n' "$(cat "$2")" >"$4"
              write_status_file "$3" 0
            }}
            run_acquire_phase \
              0 1 "$snapshot_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$build_out_dir" "$candidate_dir" \
              level_groups acquired skipped failed
            bash_args_to_json_array "${{acquired[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("acquire:same", lines[0])
        self.assertEqual(["same"], json.loads(lines[1]))
        self.assertEqual([], json.loads(lines[2]))

    def test_optional_acquisition_cleanup_failure_aborts_before_activation(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=0
            NIXBOT_IF_CHANGED=0
            NIXBOT_HOSTS_JSON='{{"optional":{{"deploy":"optional"}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            acquire_log_dir={self.work_dir / "acquire-log"}
            acquire_status_dir={self.work_dir / "acquire-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            mkdir -p "$snapshot_dir" "$acquire_log_dir" "$acquire_status_dir" \
              "$candidate_dir" "$build_out_dir"
            printf '/nix/store/new-optional\n' >"$build_out_dir/optional.path"
            level_groups=('["optional"]')
            acquired=()
            skipped=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 0; }}
            run_acquire_job() {{
              printf '%s\n' "$(cat "$2")" >"$4"
              write_status_file "$3" 1
            }}
            release_acquired_candidates() {{ return 0; }}
            set +e
            run_acquire_phase \
              0 1 "$snapshot_dir" \
              "$acquire_log_dir" "$acquire_status_dir" "$build_out_dir" "$candidate_dir" \
              level_groups acquired skipped failed
            printf 'rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{acquired[@]}}"
            bash_args_to_json_array "${{failed[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("rc:1", lines[0])
        self.assertEqual([], json.loads(lines[1]))
        self.assertEqual(["optional"], json.loads(lines[2]))
        self.assertIn("cleanup failed", result.stderr)

    def test_deploy_failure_preserves_successful_hosts_for_health(self):
        body = f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE="$ROLLBACK_MODE"
            NIXBOT_IF_CHANGED=0
            NIXBOT_HOSTS_JSON='{{"ok":{{}},"blocked":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}-$ROLLBACK_MODE
            snapshot_log_dir={self.work_dir / "snapshot-log"}-$ROLLBACK_MODE
            snapshot_status_dir={self.work_dir / "snapshot-status"}-$ROLLBACK_MODE
            deploy_log_dir={self.work_dir / "deploy-log"}-$ROLLBACK_MODE
            deploy_status_dir={self.work_dir / "deploy-status"}-$ROLLBACK_MODE
            candidate_dir={self.work_dir / "candidates"}-$ROLLBACK_MODE
            build_out_dir={self.work_dir / "build-out"}-$ROLLBACK_MODE
            rollback_log_dir={self.work_dir / "rollback-log"}-$ROLLBACK_MODE
            rollback_status_dir={self.work_dir / "rollback-status"}-$ROLLBACK_MODE
            mkdir -p "$snapshot_dir" "$snapshot_log_dir" "$snapshot_status_dir" \
              "$deploy_log_dir" "$deploy_status_dir" "$candidate_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/old-ok\n' >"$snapshot_dir/ok.path"
            printf '/nix/store/new-ok\n' >"$build_out_dir/ok.path"
            printf '/nix/store/new-ok\n' >"$candidate_dir/ok.path"
            printf '/nix/store/new-blocked\n' >"$candidate_dir/blocked.path"
            level_groups=('["ok"]' '["blocked"]')
            acquired=(ok blocked)
            success=()
            skipped=()
            snapshot_failed=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ [ "$1" != blocked ]; }}
            ensure_wave_snapshots() {{ return 0; }}
            run_deploy_job() {{ write_status_file "$3" 0; }}
            maybe_rollback_successful_hosts() {{ printf 'unexpected rollback\n'; return 1; }}
            set +e
            run_deploy_phase \
              0 1 "$snapshot_dir" \
              "$deploy_log_dir" "$deploy_status_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir" \
              level_groups success skipped failed "$candidate_dir" acquired
            printf 'rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{success[@]}}"
            """
        result = self.run_script(body, env={"ROLLBACK_MODE": "1"})

        self.assertEqual("rc:1", result.stdout.splitlines()[0])
        self.assertEqual(["ok"], json.loads(result.stdout.splitlines()[1]))
        self.assertNotIn("unexpected rollback", result.stdout)

        no_rollback = self.run_script(body, env={"ROLLBACK_MODE": "0"})
        self.assertEqual("rc:1", no_rollback.stdout.splitlines()[0])
        self.assertEqual(["ok"], json.loads(no_rollback.stdout.splitlines()[1]))
        self.assertNotIn("unexpected rollback", no_rollback.stdout)

    def test_deploy_phase_refuses_a_missing_acquired_candidate_record(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=0
            NIXBOT_HOSTS_JSON='{{"app":{{}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            deploy_log_dir={self.work_dir / "deploy-log"}
            deploy_status_dir={self.work_dir / "deploy-status"}
            candidate_dir={self.work_dir / "candidates"}
            build_out_dir={self.work_dir / "build-out"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$snapshot_dir" "$deploy_log_dir" "$deploy_status_dir" \
              "$candidate_dir" "$build_out_dir" "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/new-app\n' >"$build_out_dir/app.path"
            level_groups=('["app"]')
            acquired=(app)
            success=()
            skipped=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ return 0; }}
            run_deploy_job() {{ printf 'unexpected-deploy\n'; return 0; }}
            set +e
            run_deploy_phase \
              0 1 "$snapshot_dir" \
              "$deploy_log_dir" "$deploy_status_dir" "$build_out_dir" \
              "$rollback_log_dir" "$rollback_status_dir" \
              level_groups success skipped failed "$candidate_dir" acquired
            printf 'rc:%s\n' "$?"
            set -e
            printf 'failed:%s\n' "$failed"
            """
        )

        self.assertEqual(["rc:1", "failed:app"], result.stdout.splitlines())
        self.assertNotIn("unexpected-deploy", result.stdout)

    def test_deploy_phase_skips_readiness_for_a_wave_without_acquired_hosts(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            NIXBOT_HOSTS_JSON='{{"app":{{}}}}'
            level_groups=('["app"]')
            acquired=()
            success=()
            skipped=()
            failed=()
            ensure_deploy_wave_parent_readiness() {{ printf 'unexpected-readiness\n'; return 1; }}
            run_deploy_job() {{ printf 'unexpected-deploy\n'; return 1; }}
            run_deploy_phase \
              0 1 {self.work_dir / "snapshot"} \
              {self.work_dir / "deploy-log"} {self.work_dir / "deploy-status"} \
              {self.work_dir / "build-out"} \
              {self.work_dir / "rollback-log"} {self.work_dir / "rollback-status"} \
              level_groups success skipped failed {self.work_dir / "candidates"} acquired
            printf 'rc:%s\n' "$?"
            """
        )

        self.assertEqual(["rc:0"], result.stdout.splitlines())
        self.assertNotIn("unexpected-readiness", result.stdout)
        self.assertNotIn("unexpected-deploy", result.stdout)

    def test_failed_deploy_rolls_back_only_after_activation_admission(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            NIXBOT_HOSTS_JSON='{{"prepared":{{}},"activated":{{}},"rejected":{{}}}}'
            host_deploy_reached_activation() {{ [ "$1" = activated ]; }}
            mark_deploy_pre_switch_rejected rejected
            rollback_failed_hosts() {{
              shift 6
              printf 'rollback:%s\n' "$*"
            }}
            rollback_failed_deploy_hosts \
              {self.work_dir / "snapshot"} \
              {self.work_dir / "rollback-log"} \
              {self.work_dir / "rollback-status"} \
              prepared activated rejected
            """
        )

        self.assertEqual(["rollback:activated"], result.stdout.splitlines())
        self.assertIn(
            "deploy failed for prepared before activation; current generation unchanged, skipping rollback",
            result.stderr,
        )
        self.assertIn(
            "deploy failed for rejected during pre-switch checks; current generation unchanged, skipping rollback",
            result.stderr,
        )

    def test_deploy_wave_signal_short_circuits_before_rollbacks(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_HOSTS_JSON='{{"required":{{}},"optional":{{"deploy":"optional"}},"signaled":{{}},"ok":{{}}}}'
            status_dir={self.work_dir / "status"}
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            printf '1\n' >"$status_dir/optional.rc"
            printf '1\n' >"$status_dir/required.rc"
            printf '130\n' >"$status_dir/signaled.rc"
            printf '0\n' >"$status_dir/ok.rc"
            success=()
            skipped=()
            failed=()
            rollback_hosts_to_snapshots() {{
              shift 5
              printf 'unexpected-rollback:%s\n' "$*"
            }}
            set +e
            process_completed_deploy_wave_jobs \
              "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              success skipped failed \
              optional required signaled ok
            printf 'deploy-rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{success[@]}}"
            bash_args_to_json_array "${{skipped[@]}}"
            bash_args_to_json_array "${{failed[@]}}"
            bash_args_to_json_array "${{OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS[@]}}"
            bash_args_to_json_array "${{DEPLOY_FAILED_ROLLBACK_OK_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("deploy-rc:130", lines[0])
        self.assertEqual([], json.loads(lines[1]))
        self.assertEqual([], json.loads(lines[2]))
        self.assertEqual([], json.loads(lines[3]))
        self.assertEqual([], json.loads(lines[4]))
        self.assertEqual([], json.loads(lines[5]))
        self.assertNotIn("unexpected-rollback", result.stdout)

    def test_deploy_wave_rollback_is_gated_by_dry_run_and_no_rollback(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_HOSTS_JSON='{{"required":{{}},"optional":{{"deploy":"optional"}}}}'
            status_dir={self.work_dir / "status"}
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            printf '1\n' >"$status_dir/required.rc"
            printf '1\n' >"$status_dir/optional.rc"
            rollback_hosts_to_snapshots() {{
              printf 'unexpected-rollback:%s\n' "$*"
            }}
            run_case() {{
              local label="$1"
              DRY_RUN="$2"
              ROLLBACK_ON_FAILURE="$3"
              success=()
              skipped=()
              failed=()
              OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS=()
              DEPLOY_FAILED_ROLLBACK_OK_HOSTS=()
              set +e
              process_completed_deploy_wave_jobs \
                "$status_dir" "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
                success skipped failed \
                optional required
              printf '%s-rc:%s\n' "$label" "$?"
              set -e
              bash_args_to_json_array "${{success[@]}}"
              bash_args_to_json_array "${{skipped[@]}}"
              bash_args_to_json_array "${{failed[@]}}"
              bash_args_to_json_array "${{OPTIONAL_DEPLOY_ROLLBACK_OK_HOSTS[@]}}"
              bash_args_to_json_array "${{DEPLOY_FAILED_ROLLBACK_OK_HOSTS[@]}}"
            }}
            run_case dry 1 1
            run_case disabled 0 0
            """
        )

        lines = result.stdout.splitlines()
        self.assertNotIn("unexpected-rollback", result.stdout)
        self.assertEqual("dry-rc:1", lines[0])
        self.assertEqual([], json.loads(lines[1]))
        self.assertEqual([], json.loads(lines[2]))
        self.assertEqual(["required"], json.loads(lines[3]))
        self.assertEqual([], json.loads(lines[4]))
        self.assertEqual([], json.loads(lines[5]))
        self.assertEqual("disabled-rc:1", lines[6])
        self.assertEqual([], json.loads(lines[7]))
        self.assertEqual([], json.loads(lines[8]))
        self.assertEqual(["required"], json.loads(lines[9]))
        self.assertEqual([], json.loads(lines[10]))
        self.assertEqual([], json.loads(lines[11]))

    def test_rollback_waves_run_in_reverse_dependency_order_and_record_failures(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_PARALLEL_JOBS=2
            NIXBOT_HOSTS_JSON='{{"parent":{{}},"db":{{}},"app":{{"parent":"parent","deps":["db"]}},"side":{{"parent":"parent"}},"worker":{{"after":["app"]}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            order_file={self.work_dir / "rollback-order"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            for node in parent db app side worker; do
              printf '/nix/store/test-nixos-system-%s\n' "$node" >"$snapshot_dir/$node.path"
            done
            rollback_host_to_snapshot() {{
              printf '%s\n' "$1" >>"$order_file"
              [ "$1" != side ]
            }}
            set +e
            rollback_successful_hosts "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" parent db app side worker
            printf 'rollback-rc:%s\n' "$?"
            set -e
            cat "$order_file"
            bash_args_to_json_array "${{ROLLBACK_OK_HOSTS[@]}}"
            bash_args_to_json_array "${{ROLLBACK_FAILED_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("rollback-rc:1", lines[0])
        order = lines[1:6]
        self.assertEqual("worker", order[0])
        self.assertEqual({"app", "side"}, set(order[1:3]))
        self.assertEqual({"parent", "db"}, set(order[3:5]))
        self.assertEqual(["worker", "app", "parent", "db"], json.loads(lines[6]))
        self.assertEqual(["side"], json.loads(lines[7]))

    def test_rollback_signal_stops_later_rollback_waves(self):
        result = self.run_script(
            f"""
            init_vars
            DRY_RUN=0
            ROLLBACK_ON_FAILURE=1
            NIXBOT_PARALLEL_JOBS=1
            NIXBOT_HOSTS_JSON='{{"parent":{{}},"app":{{"parent":"parent"}},"worker":{{"after":["app"]}}}}'
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            order_file={self.work_dir / "rollback-order"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            for node in parent app worker; do
              printf '/nix/store/test-nixos-system-%s\n' "$node" >"$snapshot_dir/$node.path"
            done
            rollback_host_to_snapshot() {{
              printf '%s\n' "$1" >>"$order_file"
              [ "$1" != worker ] || return 130
            }}
            set +e
            rollback_successful_hosts "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" parent app worker
            printf 'rollback-rc:%s\n' "$?"
            set -e
            cat "$order_file"
            bash_args_to_json_array "${{ROLLBACK_OK_HOSTS[@]}}"
            bash_args_to_json_array "${{ROLLBACK_FAILED_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual(["rollback-rc:130", "worker"], lines[:2])
        self.assertEqual([], json.loads(lines[2]))
        self.assertEqual(["worker"], json.loads(lines[3]))

    def test_rollback_host_level_records_missing_snapshot_and_missing_status(self):
        result = self.run_script(
            f"""
            init_vars
            NIXBOT_PARALLEL_JOBS=1
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir"
            printf '/nix/store/test-nixos-system-ok\n' >"$snapshot_dir/ok.path"
            printf '/nix/store/test-nixos-system-nostatus\n' >"$snapshot_dir/nostatus.path"
            ok_hosts=()
            failed_hosts=()
            run_rollback_job() {{
              if [ "$1" = ok ]; then
                write_status_file "$3" 0
              fi
              return 0
            }}
            set +e
            rollback_host_level_to_snapshots \
              "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              ok_hosts failed_hosts \
              ok missing nostatus
            printf 'level-rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{ok_hosts[@]}}"
            bash_args_to_json_array "${{failed_hosts[@]}}"
            printf 'missing-status:%s\n' "$(cat "$rollback_status_dir/missing.rc")"
            if [ -e "$rollback_status_dir/nostatus.rc" ]; then
              printf 'nostatus-status:%s\n' "$(cat "$rollback_status_dir/nostatus.rc")"
            else
              printf 'nostatus-status:missing\n'
            fi
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("level-rc:1", lines[0])
        self.assertEqual(["ok"], json.loads(lines[1]))
        self.assertEqual(["missing", "nostatus"], json.loads(lines[2]))
        self.assertEqual("missing-status:snapshot-missing", lines[3])
        self.assertEqual("nostatus-status:missing", lines[4])

    def test_leaf_health_failure_does_not_roll_back_hosts(self):
        result = self.run_script(
            f"""
            init_vars
            ROLLBACK_ON_FAILURE=1
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            health_log_dir={self.work_dir / "health-log"}
            health_status_dir={self.work_dir / "health-status"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" "$health_log_dir" "$health_status_dir"
            successful=(app db)
            run_post_switch_health_check() {{
              [ "$1" = db ]
            }}
            rollback_failed_health_hosts() {{
              shift 3
              printf 'health-rollback:%s\n' "$*"
              HEALTH_FAILED_ROLLBACK_OK_HOSTS+=("$@")
            }}
            maybe_rollback_successful_hosts() {{
              shift 3
              printf 'remaining-rollback:%s\n' "$*"
              ROLLBACK_OK_HOSTS+=("$@")
            }}
            set +e
            run_post_switch_health_check_phase \
              "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              "$health_log_dir" "$health_status_dir" \
              0 1 successful
            printf 'health-rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{successful[@]}}"
            bash_args_to_json_array "${{HEALTH_FAILED_HOSTS[@]}}"
            bash_args_to_json_array "${{HEALTH_FAILED_ROLLBACK_OK_HOSTS[@]}}"
            bash_args_to_json_array "${{ROLLBACK_OK_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("health-rc:1", lines[0])
        self.assertEqual(["db"], json.loads(lines[1]))
        self.assertEqual(["app"], json.loads(lines[2]))
        self.assertEqual([], json.loads(lines[3]))
        self.assertEqual([], json.loads(lines[4]))

    def test_structural_health_failure_rolls_back_only_failed_host(self):
        result = self.run_script(
            f"""
            init_vars
            ROLLBACK_ON_FAILURE=1
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            health_log_dir={self.work_dir / "health-log"}
            health_status_dir={self.work_dir / "health-status"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" "$health_log_dir" "$health_status_dir"
            successful=(app db)
            run_post_switch_health_check() {{
              [ "$1" = db ] && return 0
              return 3
            }}
            rollback_failed_health_hosts() {{
              shift 3
              printf 'health-rollback:%s\n' "$*"
              HEALTH_FAILED_ROLLBACK_OK_HOSTS+=("$@")
            }}
            maybe_rollback_successful_hosts() {{
              printf 'unexpected-group-rollback\n'
              return 1
            }}
            set +e
            run_post_switch_health_check_phase \
              "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              "$health_log_dir" "$health_status_dir" \
              0 1 successful
            printf 'health-rc:%s\n' "$?"
            set -e
            bash_args_to_json_array "${{successful[@]}}"
            bash_args_to_json_array "${{HEALTH_FAILED_HOSTS[@]}}"
            bash_args_to_json_array "${{HEALTH_FAILED_ROLLBACK_OK_HOSTS[@]}}"
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("health-rollback:app", lines[0])
        self.assertEqual("health-rc:1", lines[1])
        self.assertEqual(["db"], json.loads(lines[2]))
        self.assertEqual(["app"], json.loads(lines[3]))
        self.assertEqual(["app"], json.loads(lines[4]))
        self.assertNotIn("unexpected-group-rollback", result.stdout)

    def test_health_check_success_output_is_concise(self):
        result = self.run_script(
            f"""
            init_vars
            ROLLBACK_ON_FAILURE=1
            snapshot_dir={self.work_dir / "snapshot"}
            rollback_log_dir={self.work_dir / "rollback-log"}
            rollback_status_dir={self.work_dir / "rollback-status"}
            health_log_dir={self.work_dir / "health-log"}
            health_status_dir={self.work_dir / "health-status"}
            mkdir -p "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" "$health_log_dir" "$health_status_dir"
            successful=(app)
            run_post_switch_health_check() {{ return 0; }}
            run_post_switch_health_check_phase \
              "$snapshot_dir" "$rollback_log_dir" "$rollback_status_dir" \
              "$health_log_dir" "$health_status_dir" \
              0 1 successful
            health_check_cmd="$(build_post_switch_health_check_cmd '' app)"
            grep -F '[health-check] ok' <<<"$health_check_cmd"
            grep -F '_remote_health_check_unit_rows ()' <<<"$health_check_cmd"
            grep -F '_remote_health_check_expected_runtime ()' <<<"$health_check_cmd"
            grep -F '_remote_health_check_pending_start_job_for_unit ()' <<<"$health_check_cmd"
            """
        )

        self.assertIn("[health-check] ok", result.stdout)
        self.assertIn("Scanning..", result.stderr)
        self.assertNotIn("Scanning deployed hosts for failed units", result.stderr)
        self.assertNotIn("All deployed hosts healthy", result.stderr)

    def test_run_hosts_uses_verify_jobs_for_health_check_fanout(self):
        order_file = self.work_dir / "health-order"
        result = self.run_script(
            f"""
            init_vars
            ACTION=deploy
            HOST_ACTION=deploy
            VERIFY_AFTER_DEPLOY=1
            ROLLBACK_ON_FAILURE=0
            NIXBOT_VERIFY_JOBS=2
            NIXBOT_PARALLEL_JOBS=1
            BUILD_JOBS=1
            DRY_RUN=0
            selected='{{"required":{{"app":{{}},"db":{{}}}},"optional":{{}},"signaled":{{}},"canceled":{{}}}}'
            selected_host_levels_json() {{ printf '%s\n' '[[\"app\",\"db\"]]'; }}
            prepare_build_plan() {{ return 0; }}
            run_build_phase() {{
              local -n built_ref="$7"
              built_ref=(app db)
              return 0
            }}
            run_snapshot_phase() {{ return 0; }}
            run_acquire_phase() {{
              local -n acquired_ref="${{9}}"
              acquired_ref=(app db)
              return 0
            }}
            validate_acquired_candidate_records() {{ return 0; }}
            run_deploy_phase() {{
              local -n successful_ref="${{10}}"
              successful_ref=(app db)
              return 0
            }}
            run_post_switch_health_check() {{
              printf 'start:%s\n' "$1" >>{order_file}
              if [ "$1" = app ]; then
                while [ ! -e {self.work_dir / "db-started"} ]; do sleep 0.05; done
              else
                : >{self.work_dir / "db-started"}
              fi
              printf 'finish:%s\n' "$1" >>{order_file}
              return 0
            }}
            run_hosts "$selected"
            cat {order_file}
            """
        )

        self.assertEqual(
            ["start:app", "start:db", "finish:db", "finish:app"],
            result.stdout.splitlines(),
        )

    def test_run_hosts_completes_fleet_acquisition_before_any_deploy(self):
        order_file = self.work_dir / "phase-order"
        result = self.run_script(
            f"""
            init_vars
            ACTION=deploy
            HOST_ACTION=deploy
            VERIFY_AFTER_DEPLOY=0
            ROLLBACK_ON_FAILURE=0
            NIXBOT_VERIFY_JOBS=1
            NIXBOT_PARALLEL_JOBS=2
            BUILD_JOBS=1
            DRY_RUN=0
            selected='{{"required":{{"app":{{}},"db":{{}}}},"optional":{{}},"signaled":{{}},"canceled":{{}}}}'
            selected_host_levels_json() {{ printf '%s\n' '[["app","db"]]'; }}
            prepare_build_plan() {{ return 0; }}
            run_build_phase() {{
              local -n built_ref="$7"
              built_ref=(app db)
              return 0
            }}
            run_snapshot_phase() {{ return 0; }}
            run_acquire_phase() {{
              local -n acquired_ref="${{9}}"
              printf 'acquire:app\nacquire:db\n' >>{order_file}
              acquired_ref=(app db)
              return 0
            }}
            validate_acquired_candidate_records() {{ return 0; }}
            run_deploy_phase() {{
              local -n successful_ref="${{10}}"
              printf 'deploy:app\ndeploy:db\n' >>{order_file}
              successful_ref=(app db)
              return 0
            }}
            run_hosts "$selected"
            cat {order_file}
            """
        )

        self.assertEqual(
            ["acquire:app", "acquire:db", "deploy:app", "deploy:db"],
            result.stdout.splitlines(),
        )

    def test_run_hosts_acquisition_failure_prevents_every_activation(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            HOST_ACTION=deploy
            VERIFY_AFTER_DEPLOY=0
            ROLLBACK_ON_FAILURE=0
            NIXBOT_VERIFY_JOBS=1
            NIXBOT_PARALLEL_JOBS=2
            BUILD_JOBS=1
            DRY_RUN=0
            selected='{"required":{"app":{},"db":{}},"optional":{},"signaled":{},"canceled":{}}'
            selected_host_levels_json() { printf '%s\n' '[["app","db"]]'; }
            prepare_build_plan() { return 0; }
            run_build_phase() {
              local -n built_ref="$7"
              built_ref=(app db)
              return 0
            }
            run_snapshot_phase() { return 0; }
            run_acquire_phase() { return 23; }
            run_deploy_phase() { printf 'unexpected-deploy\n'; return 0; }
            set +e
            run_hosts "$selected"
            printf 'rc:%s\n' "$?"
            """
        )

        self.assertEqual(["rc:23"], result.stdout.splitlines())
        self.assertNotIn("unexpected-deploy", result.stdout)

    def test_deploy_failure_detection_ignores_optional_signal_and_pre_activation_cancel(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            ensure_tmp_dir
            NIXBOT_HOSTS_JSON='{{"required":{{}},"optional":{{"deploy":"optional"}},"signaled":{{}},"canceled":{{}}}}'
            status_dir={self.work_dir / "status"}
            mkdir -p "$status_dir"
            printf '1\n' >"$status_dir/optional.rc"
            printf '130\n' >"$status_dir/signaled.rc"
            printf '1\n' >"$status_dir/canceled.rc"
            printf '1\n' >"$status_dir/required.rc"
            : >"$(deploy_pre_activation_cancel_marker_file canceled)"
            find_completed_required_deploy_failure "$status_dir" optional signaled canceled required
            """
        )

        self.assertEqual("required", result.stdout.strip())

    def test_pre_activation_fail_fast_cancels_only_jobs_that_have_not_reached_activation(self):
        result = self.run_script(
            f"""
            init_vars
            RUNTIME_WORK_ROOT={self.work_dir / "runtime"}
            RUNTIME_WORK_FALLBACK_ROOT={self.work_dir / "runtime-fallback"}
            RUNTIME_WORK_DIR={self.work_dir / "runtime" / "run-test.id"}
            NIXBOT_DIAG_DIR={self.work_dir / "runtime" / "diag-test.id"}
            NIXBOT_CANCEL_TERM_GRACE_SECS=0
            mkdir -p "$RUNTIME_WORK_DIR" "$NIXBOT_DIAG_DIR"
            ensure_tmp_dir
            pre_alive=1
            active_alive=1
            kill() {{
              local signal="$1" pid="$2"
              if [ "$signal" = "-0" ]; then
                case "$pid" in
                  111) [ "$pre_alive" -eq 1 ] ;;
                  222) [ "$active_alive" -eq 1 ] ;;
                  *) return 1 ;;
                esac
                return "$?"
              fi
              return 0
            }}
            terminate_pid_tree() {{
              printf 'terminate:%s:%s\n' "$1" "$2"
              [ "$1" = 111 ] && pre_alive=0
              [ "$1" = 222 ] && active_alive=0
              return 0
            }}
            host_deploy_activation_unit_running() {{ return 1; }}
            register_deploy_job_pid pre 111
            register_deploy_job_pid active 222
            mark_deploy_activation_started active
            terminate_pre_activation_deploy_jobs failed
            [ -e "$(deploy_pre_activation_cancel_marker_file pre)" ] && printf 'pre-canceled\n'
            [ -e "$(deploy_pre_activation_cancel_marker_file active)" ] || printf 'active-not-canceled\n'
            [ "$active_alive" -eq 1 ] && printf 'active-still-running\n'
            """
        )

        lines = result.stdout.splitlines()
        self.assertEqual("terminate:111:TERM", lines[0])
        self.assertEqual(["pre-canceled", "active-not-canceled", "active-still-running"], lines[1:])
        self.assertIn("leaving active activation to finish", result.stderr)
        self.assertIn("canceling pre-activation deploy for pre", result.stderr)

    def test_interrupt_request_exits_before_deploy_and_escalates_active_deploy_cancel(self):
        result = self.run_script(
            """
            init_vars
            NIXBOT_FORCE_CANCEL_SIGNAL_COUNT=3
            NIXBOT_FORCE_CANCEL_WINDOW_SECS=60
            terminate_background_jobs() { printf 'terminate:%s\n' "${1:-normal}"; }
            cancel_active_deploy_activation_units() { printf 'remote-cancel\n'; }

            active_deploy_jobs_running() { return 1; }
            deploy_jobs_started() { return 1; }
            set +e
            (request_cancel 130 INT)
            printf 'before-deploy-rc:%s\n' "$?"
            set -e

            NIXBOT_CANCEL_REQUESTED=0
            active_deploy_jobs_running() { return 0; }
            deploy_jobs_started() { return 0; }
            request_cancel 130 INT
            printf 'after-first:%s force:%s\n' "$NIXBOT_CANCEL_REQUESTED" "$(force_cancel_requested && printf yes || printf no)"
            request_cancel 130 INT
            printf 'after-second:%s force:%s\n' "$NIXBOT_CANCEL_REQUESTED" "$(force_cancel_requested && printf yes || printf no)"
            set +e
            (request_cancel 130 INT)
            printf 'force-rc:%s\n' "$?"
            set -e
            """
        )

        self.assertEqual(
            [
                "terminate:normal",
                "before-deploy-rc:130",
                "after-first:1 force:no",
                "after-second:2 force:no",
                "remote-cancel",
                "terminate:force",
                "force-rc:130",
            ],
            result.stdout.splitlines(),
        )
        self.assertIn("no deploy job has started, canceling local jobs", result.stderr)
        self.assertIn("waiting for active deploy jobs to finish", result.stderr)
        self.assertIn("best-effort canceling activation", result.stderr)

    def test_run_summary_failure_detection_includes_deploy_health_rollback_and_tf_failures(self):
        result = self.run_script(
            """
            init_vars
            clear_run_summary_state
            run_summary_has_failures || printf 'clean\n'
            RUN_SUMMARY_DEPLOY_FAILED_HOSTS=(app)
            run_summary_has_failures && printf 'deploy-failed\n'
            clear_run_summary_state
            RUN_SUMMARY_HEALTH_FAILED_HOSTS=(app)
            run_summary_has_failures && printf 'health-failed\n'
            clear_run_summary_state
            RUN_SUMMARY_ROLLBACK_FAILED_HOSTS=(app)
            run_summary_has_failures && printf 'rollback-failed\n'
            clear_run_summary_state
            RUN_SUMMARY_TF_STATUSES=(ok skip fail)
            run_summary_has_failures && printf 'tf-failed\n'
            """
        )

        self.assertEqual(
            ["clean", "deploy-failed", "health-failed", "rollback-failed", "tf-failed"],
            result.stdout.splitlines(),
        )

    def test_host_log_filter_skips_prefix_when_prefix_context_is_active(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            FORCE_PREFIX_HOST_LOGS=1
            emit_inner() {
              printf 'inner\\n' | host_log_filter web
            }
            printf 'outer\\n' | host_log_filter web
            run_with_host_log_prefix_context deploy emit_inner
            """
        )

        self.assertEqual(["| web | outer", "inner"], result.stdout.splitlines())

    def test_host_log_filter_formats_build_output_when_prefixing(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            FORCE_PREFIX_HOST_LOGS=1
            printf '%s\n' \
              "building '/nix/store/yvvwqh01fjjxapp8pc428zv823fidr2y-0001-fix-paths.patch.drv'..." \
              "copying path '/nix/store/7bwghrlajrnsxyz08fmfyaj23lp6c1cq-asar-3.2.4' from 'https://cache.nixos.org'..." |
              host_log_filter pvl-l5 build
            """
        )

        self.assertEqual(
            [
                "| pvl-l5 | [build] yvvwqh01fjjxapp8pc428zv823fidr2y-0001-fix-paths.patch.drv",
                "| pvl-l5 | [copy] 7bwghrlajrnsxyz08fmfyaj23lp6c1cq-asar-3.2.4",
            ],
            result.stdout.splitlines(),
        )

    def test_run_streamed_host_command_prefixes_nested_host_logs_once(self):
        log_file = self.work_dir / "streamed.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            FORCE_PREFIX_HOST_LOGS=1
            emit_nested_host_output() {{
              printf 'nested\\n' | host_log_filter web
            }}
            run_streamed_host_command deploy web {log_file} emit_nested_host_output
            printf 'log:%s\\n' "$(cat {log_file})"
            """
        )

        self.assertEqual(
            ["| web | nested", "log:| web | nested"],
            result.stdout.splitlines(),
        )

    def test_run_streamed_host_command_keeps_persisted_log_plain_when_terminal_is_colored(self):
        log_file = self.work_dir / "streamed-color.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            FORCE_PREFIX_HOST_LOGS=1
            emit_nested_host_output() {{
              printf 'nested\\n' | host_log_filter web
            }}
            run_streamed_host_command deploy web {log_file} emit_nested_host_output >/dev/null
            if LC_ALL=C grep -q $'\\033' {log_file}; then
              printf 'ansi-log\n'
            else
              printf 'log:%s\n' "$(cat {log_file})"
            fi
            """
        )

        self.assertEqual(["log:| web | nested"], result.stdout.splitlines())

    def test_run_streamed_host_command_strips_colored_inner_headers_from_log(self):
        log_file = self.work_dir / "streamed-rollback.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            FORCE_PREFIX_HOST_LOGS=1
            emit_rollback_output() {{
              log_host_stage rollback web
              printf 'body\\n'
            }}
            run_streamed_host_command rollback web {log_file} emit_rollback_output
            if LC_ALL=C grep -q $'\\033' {log_file}; then
              printf 'ansi-log\n'
            else
              printf 'plain-log\n'
            fi
            printf 'log:%s\n' "$(grep -m1 'rollback' {log_file})"
            """
        )

        self.assertIn("| \x1b[90mweb\x1b[0m |", result.stdout)
        self.assertEqual(["plain-log", "log:| web | -------- web | rollback --------"], result.stdout.splitlines()[-2:])

    def test_run_streamed_host_command_keeps_unprefixed_persisted_log_plain(self):
        log_file = self.work_dir / "streamed-unprefixed-color.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            FORCE_PREFIX_HOST_LOGS=0
            emit_colored_output() {{
              log_host_stage rollback web
              printf 'body\\n'
            }}
            run_streamed_host_command rollback web {log_file} emit_colored_output >/dev/null
            if LC_ALL=C grep -q $'\\033' {log_file}; then
              printf 'ansi-log\n'
            else
              printf 'plain-log\n'
            fi
            printf 'log:%s\n' "$(grep -m1 'rollback' {log_file})"
            """
        )

        self.assertEqual(["plain-log", "log:-------- web | rollback --------"], result.stdout.splitlines())

    def test_format_host_console_logs_normalizes_activation_systemd_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[activation] abird-gondor-corp: unit=nixbot-switch.service elapsed=254s state=active/running result=success main_pid=285969' \
              '[activation] abird-gondor-corp: no active systemd jobs; waiting for activation process or remote systemd-run timeout' \
              '[activation] abird-gondor-corp: pending user units for abird:' \
              'abird-librechat-verify.service                                                            loaded activating start  start podman: abird: librechat verify' \
              'abird-stalwart.service                                                                    loaded activating start  start podman: abird: stalwart' |
              format_host_console_logs abird-gondor-corp activation
            """
        )

        self.assertEqual(
            [
                "[activation] unit=nixbot-switch.service elapsed=254s state=active/running result=success main_pid=285969",
                '[activation] system_jobs=0 wait="activation process or remote systemd-run timeout"',
                "[activation] user=abird pending units:",
                "[activation] user=abird unit=abird-librechat-verify.service load=loaded state=activating/start",
                "[activation] user=abird unit=abird-stalwart.service load=loaded state=activating/start",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_pre_switch_failed_units(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[pre-switch] preserving failed user units for abird for post-switch reconciliation:' \
              '3eec9bc93109463a0eb8d370b22898128ceafe2c3556ec9dd195702d18b90bbc-451d0684e148fa1d.service loaded failed failed [systemd-run] /nix/store/cg7lrm717far6vj9dqbq2rz080jglk04-podman-5.8.2/bin/.podman-wrapped healthcheck run 3eec9bc93109463a0eb8d370b22898128ceafe2c3556ec9dd195702d18b90bbc' \
              'abird-gatus-verify.service loaded failed failed podman: abird: gatus verify' |
              format_host_console_logs abird-gondor-corp deploy
            """
        )

        self.assertEqual(
            [
                "[pre-switch] user=abird preserving failed units for post-switch reconciliation:",
                "[pre-switch] user=abird unit=podman-healthcheck:3eec9bc93109 load=loaded state=failed/failed",
                "[pre-switch] user=abird unit=abird-gatus-verify.service load=loaded state=failed/failed",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_health_check_settling_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[health-check] deployment work still settling:' \
              '[user abird units still settling]' \
              'abird-graphiti.service      loaded activating   start        start podman: abird: graphiti' \
              'abird-postgres.service      loaded deactivating stop-sigterm       podman: abird: postgres' \
              '[user abird]' \
              'starting graphiti_neo4j_1 Up 44 seconds (starting)' \
              'unhealthy novu_worker_1 Up 3 minutes (unhealthy)' |
              format_host_console_logs abird-gondor-data health
            """
        )

        self.assertEqual(
            [
                "[health-check] deployment work still settling:",
                "[health-check] user=abird units still settling:",
                "[health-check] user=abird unit=abird-graphiti.service load=loaded state=activating/start",
                "[health-check] user=abird unit=abird-postgres.service load=loaded state=deactivating/stop-sigterm",
                "[health-check] user=abird Podman containers:",
                '[health-check] user=abird container=graphiti_neo4j_1 health=starting status="Up 44 seconds (starting)"',
                '[health-check] user=abird container=novu_worker_1 health=unhealthy status="Up 3 minutes (unhealthy)"',
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_health_check_rootless_mutation_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[health-check] deployment work still settling:' \
              '[user abird rootless podman mutations]' \
              'rootless-mutation abird-novu pid=123 reason=compose up startedAt=456' |
              format_host_console_logs abird-gondor-corp health
            """
        )

        self.assertEqual(
            [
                "[health-check] deployment work still settling:",
                "[health-check] user=abird rootless Podman mutations:",
                "[health-check] user=abird rootless-mutation service=abird-novu pid=123 reason=compose up startedAt=456",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_health_check_failed_unit_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[health-check] FAILED units for user abird:' \
              'abird-superset.service loaded failed failed podman: abird: superset' \
              '[health-check] FAILED system units:' \
              'nginx.service loaded failed failed Nginx' |
              format_host_console_logs abird-gondor-corp health
            """
        )

        self.assertEqual(
            [
                "[health-check] user=abird failed units:",
                "[health-check] user=abird unit=abird-superset.service load=loaded state=failed/failed",
                "[health-check] failed system units:",
                "[health-check] failed-system unit=nginx.service load=loaded state=failed/failed",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_policy_ignored_system_unit_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[health-check] failed system units ignored by host policy:' \
              'systemd-backlight@backlight:nvidia_wmi_ec_backlight.service loaded failed failed NVIDIA WMI backlight' |
              format_host_console_logs pvl-a1 health
            """
        )

        self.assertEqual(
            [
                "[health-check] failed system units ignored by host policy:",
                "[health-check] ignored-failed-system unit=systemd-backlight@backlight:nvidia_wmi_ec_backlight.service load=loaded state=failed/failed",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_transient_healthcheck_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[health-check] transient Podman healthcheck units observed for user abird; checking current container health:' \
              '6375500a7640972d83146c8cf5023f1134dcf68f6daba5497b1f9a984be323e8-6c847d284f7e5a7f.service loaded failed failed [systemd-run] /nix/store/cg7lrm717far6vj9dqbq2rz080jglk04-podman-5.8.2/bin/.podman-wrapped healthcheck run 6375500a7640972d83146c8cf5023f1134dcf68f6daba5497b1f9a984be323e8' |
              format_host_console_logs abird-gondor-corp health
            """
        )

        self.assertEqual(
            [
                "[health-check] user=abird transient Podman healthcheck units observed; checking current container health:",
                "[health-check] transient-podman-healthcheck unit=podman-healthcheck:6375500a7640 load=loaded state=failed/failed",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_deploy_noise_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              "copying 0 paths..." \
              "copying path '/nix/store/brbx9p0njc68if6ifnzj5xj8l9galn1x-unit-abird-nginx.service' to 'ssh-ng://nixbot@10.10.30.20'..." \
              "Copying built closure to abird-gondor-corp: /nix/store/psw1cvrrrs924vw8mrgl9il3d9aps7xw-nixos-system-abird-corp-lxc-26.05.20260710.8f0500b" \
              "/nix/store/gqxs5gf3playfnikij13ram6831xnlrn-nixos-system-abird-proxy-lxc" \
              "[pre-activation] pulling declared Podman Compose images from /nix/store/def456-nixos-system/share/podman-compose/image-pulls.json" \
              "[prefetch-ai-model] start total=2" \
              "[prefetch-ai-model] ok=1/2 deferred=1 failed=0" \
              "Checking switch inhibitors... done" \
              "activating the configuration..." \
              "setting up /etc..." |
              format_host_console_logs abird-gondor-proxy deploy
            """
        )

        self.assertEqual(
            [
                "[copy] closure already present",
                "[copy] brbx9p0njc68if6ifnzj5xj8l9galn1x-unit-abird-nginx.service",
                "[copy] built closure psw1cvrrrs924vw8mrgl9il3d9aps7xw-nixos-system-abird-corp-lxc-26.05.20260710.8f0500b",
                "[store] gqxs5gf3playfnikij13ram6831xnlrn-nixos-system-abird-proxy-lxc",
                "[prefetch-podman-image] start",
                "[prefetch-ai-model] start total=2",
                "[prefetch-ai-model] ok=1/2 deferred=1 failed=0",
                "[switch] inhibitors ok",
                "[switch] activating configuration",
                "[switch] updating /etc",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_build_noise_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              "building '/nix/store/yvvwqh01fjjxapp8pc428zv823fidr2y-0001-fix-paths.patch.drv'..." \
              "copying path '/nix/store/7bwghrlajrnsxyz08fmfyaj23lp6c1cq-asar-3.2.4' from 'https://cache.nixos.org'..." \
              "/nix/store/def456-nixos-system-pvl-l5" |
              format_host_console_logs pvl-l5 build
            """
        )

        self.assertEqual(
            [
                "[build] yvvwqh01fjjxapp8pc428zv823fidr2y-0001-fix-paths.patch.drv",
                "[copy] 7bwghrlajrnsxyz08fmfyaj23lp6c1cq-asar-3.2.4",
                "[store] def456-nixos-system-pvl-l5",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_normalizes_agenix_and_user_unit_rows(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              "[agenix] creating new generation in /run/agenix.d/9" \
              "[agenix] decrypting secrets..." \
              "decrypting '/nix/store/hash-secret.key.age' to '/run/agenix.d/9/service-secret'..." \
              "[agenix] symlinking new secrets to /run/agenix (generation 9)..." \
              "[agenix] removing old secrets (generation 8)..." \
              "[agenix] chowning..." \
              "reloading user units for abird..." \
              "stopping the following user units: abird-managed.target, abird-nginx-ready.target" \
              "restarting the following user units: nixos-activation.service" \
              "restarting sysinit-reactivation.target" |
              format_host_console_logs abird-gondor-corp deploy
            """
        )

        self.assertEqual(
            [
                "[agenix] creating generation=9",
                "[agenix] decrypting secrets",
                "[agenix] decrypted service-secret",
                "[agenix] generation=9 active",
                "[agenix] removed generation=8",
                "[agenix] fixing ownership",
                "[user-units] user=abird reload",
                '[user-units] user=abird action=stopping count=2 units="abird-managed.target, abird-nginx-ready.target"',
                '[user-units] user=abird action=restarting count=1 units="nixos-activation.service"',
                '[system-units] action=restart count=1 units="sysinit-reactivation.target"',
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_is_passthrough_for_github_mode(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=gh
            printf '%s\n' \
              '[activation] app: no active systemd jobs; waiting for activation process or remote systemd-run timeout' \
              '[activation] app: pending user units for abird:' \
              'abird-stalwart.service loaded activating start start podman: abird: stalwart' |
              format_host_console_logs app activation
            """
        )

        self.assertEqual(
            [
                "[activation] app: no active systemd jobs; waiting for activation process or remote systemd-run timeout",
                "[activation] app: pending user units for abird:",
                "abird-stalwart.service loaded activating start start podman: abird: stalwart",
            ],
            result.stdout.splitlines(),
        )

    def test_tee_prefixed_host_logs_keeps_raw_file_log_while_formatting_console(self):
        log_file = self.work_dir / "display-filter.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            printf '%s\n' \
              '[activation] app: no active systemd jobs; waiting for activation process or remote systemd-run timeout' \
              '[activation] app: pending user units for abird:' \
              'abird-stalwart.service loaded activating start start podman: abird: stalwart' |
              tee_prefixed_host_logs app {log_file} activation
            sed 's/^/log:/' {log_file}
            """
        )

        self.assertEqual(
            [
                '| app | [activation] system_jobs=0 wait="activation process or remote systemd-run timeout"',
                "| app | [activation] user=abird pending units:",
                "| app | [activation] user=abird unit=abird-stalwart.service load=loaded state=activating/start",
                "log:| app | [activation] app: no active systemd jobs; waiting for activation process or remote systemd-run timeout",
                "log:| app | [activation] app: pending user units for abird:",
                "log:| app | abird-stalwart.service loaded activating start start podman: abird: stalwart",
            ],
            result.stdout.splitlines(),
        )

    def test_format_host_console_logs_colors_failure_and_suspicious_output(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            printf '%s\n' \
              '[health-check] FAILED service failures detected after deploy' \
              '[prefetch-ai-model] ok=0/1 deferred=0 failed=1' \
              'warning: Target-side build-cache copy to app did not complete in auto mode; relaying through local client' \
              'starting graphiti_neo4j_1 Up 44 seconds (starting)' |
              format_host_console_logs app health
            """
        )

        lines = result.stdout.splitlines()
        self.assertIn("\x1b[31m", lines[0])
        self.assertIn("\x1b[31m", lines[1])
        self.assertIn("\x1b[38;5;178m", lines[2])
        self.assertNotIn("\x1b[31m", lines[2])
        self.assertIn("\x1b[38;5;178m", lines[3])

    def test_format_host_console_logs_colors_systemd_failure_shapes(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            printf '%s\n' \
              'Failed to start user unit abird-managed.target' \
              'warning: user activation for abird failed' \
              '× abird-host-agent-holds.service - Reconcile durable host-agent holds' \
              '     Active: failed (Result: exit-code) since Sun 2026-07-12 12:45:52 +08; 25ms ago' \
              '    Process: 11485 ExecStart=/nix/store/helper apply (code=exited, status=1/FAILURE)' \
              'deploy failed for abird-gondor-id; attempting host-local rollback' \
              'warning: remote activation still settling' |
              format_host_console_logs app deploy
            """
        )

        lines = result.stdout.splitlines()
        for line in lines[:6]:
            self.assertIn("\x1b[31m", line)
        self.assertIn("\x1b[38;5;178m", lines[6])

    def test_append_host_log_filter_keeps_persisted_log_plain_when_terminal_is_colored(self):
        log_file = self.work_dir / "append-color.log"
        result = self.run_script(
            f"""
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            FORCE_PREFIX_HOST_LOGS=1
            printf 'built-path\\n' | append_host_log_filter web {log_file}
            if LC_ALL=C grep -q $'\\033' {log_file}; then
              printf 'ansi-log\n'
            else
              printf 'log:%s\n' "$(cat {log_file})"
            fi
            """
        )

        self.assertEqual(["log:| web | built-path"], result.stdout.splitlines())

    def test_print_run_summary_host_color_does_not_inherit_rollback_phase(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            RUN_SUMMARY_SELECTED_HOSTS=(web)
            RUN_SUMMARY_DEPLOY_OK_HOSTS=(web)
            _NIXBOT_HOST_LOG_PHASE=rollback
            print_run_summary 0
            """
        )

        self.assertNotIn("\x1b[90mweb\x1b[0m", result.stderr)
        self.assertIn("web", result.stderr)

    def test_print_run_summary_colors_host_lines_by_outcome(self):
        result = self.run_script(
            """
            init_vars
            ACTION=deploy
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            RUN_SUMMARY_SELECTED_HOSTS=(okhost rolled skipped optional failed)
            RUN_SUMMARY_DEPLOY_OK_HOSTS=(okhost)
            RUN_SUMMARY_ROLLBACK_OK_HOSTS=(rolled)
            RUN_SUMMARY_DEPLOY_SKIPPED_HOSTS=(skipped)
            RUN_SUMMARY_OPTIONAL_DEPLOY_ROLLBACK_FAILED_HOSTS=(optional)
            RUN_SUMMARY_DEPLOY_FAILED_HOSTS=(failed)
            print_run_summary 1
            """
        )

        lines = result.stderr.splitlines()
        self.assertIn("  - okhost: \x1b[32mok\x1b[0m", lines)
        self.assertIn("\x1b[90m  - rolled: rolled back\x1b[0m", lines)
        self.assertIn("\x1b[90m  - skipped: ok (skip)\x1b[0m", lines)
        self.assertIn("\x1b[38;5;178m  - optional: optional (rollback failed)\x1b[0m", lines)
        self.assertIn("\x1b[31m  - failed: FAIL (deploy)\x1b[0m", lines)
        self.assertNotIn("\x1b[90mokhost\x1b[0m", result.stderr)
        self.assertNotIn("\x1b[36mokhost\x1b[0m", result.stderr)


    def test_should_use_color_respects_no_color_and_force_color(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            unset NO_COLOR
            should_use_color && printf 'default-yes\\n' || printf 'default-no\\n'
            NO_COLOR=1 should_use_color && printf 'nocolor-yes\\n' || printf 'nocolor-no\\n'
            NIXBOT_FORCE_COLOR=1 should_use_color && printf 'force-yes\\n' || printf 'force-no\\n'
            """
        )
        lines = result.stdout.splitlines()
        self.assertIn(lines[0], ("default-yes", "default-no"))
        self.assertEqual(lines[1], "nocolor-no")
        self.assertEqual(lines[2], "force-yes")

    def test_should_use_color_disabled_in_github_actions_mode(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=gh
            should_use_color && printf 'gh-yes\\n' || printf 'gh-no\\n'
            LOG_FORMAT=plain
            GITHUB_ACTIONS=true should_use_color && printf 'auto-gh-yes\\n' || printf 'auto-gh-no\\n'
            """
        )
        self.assertEqual(result.stdout.splitlines(), ["gh-no", "auto-gh-no"])

    def test_host_color_index_is_stable_and_within_palette(self):
        result = self.run_script(
            """
            init_vars
            printf 'idx-alpha:%s\\n' "$(host_color_index alpha)"
            printf 'idx-alpha2:%s\\n' "$(host_color_index alpha)"
            printf 'idx-bravo:%s\\n' "$(host_color_index bravo)"
            printf 'palette-size:%s\\n' "${#_NIXBOT_HOST_PALETTE[@]}"
            """
        )
        lines = result.stdout.splitlines()
        alpha_idx = lines[0].split(":")[1]
        alpha_idx2 = lines[1].split(":")[1]
        bravo_idx = lines[2].split(":")[1]
        palette_size = int(lines[3].split(":")[1])
        self.assertEqual(alpha_idx, alpha_idx2)
        self.assertNotEqual(alpha_idx, bravo_idx)
        self.assertGreaterEqual(int(alpha_idx), 0)
        self.assertLess(int(alpha_idx), palette_size)

    def test_host_color_code_uses_gray_for_rollback_phase(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            printf 'deploy:%s\\n' "$(host_color_code web deploy)"
            printf 'rollback:%s\\n' "$(host_color_code web rollback)"
            printf 'gray:%s\\n' "${_NIXBOT_C_GRAY}"
            """
        )
        lines = result.stdout.splitlines()
        deploy_code = lines[0].split(":", 1)[1]
        rollback_code = lines[1].split(":", 1)[1]
        gray_code = lines[2].split(":", 1)[1]
        self.assertNotEqual(deploy_code, rollback_code)
        self.assertEqual(rollback_code, gray_code)

    def test_colorize_wraps_text_when_color_enabled(self):
        result = self.run_script(
            """
            init_vars
            LOG_FORMAT=plain
            NIXBOT_FORCE_COLOR=1
            printf '%s\\n' "$(colorize "${_NIXBOT_C_GREEN}" hello)"
            printf '%s\\n' "$(NIXBOT_FORCE_COLOR= colorize "${_NIXBOT_C_GREEN}" hello)"
            """
        )
        lines = result.stdout.splitlines()
        self.assertIn("hello", lines[0])
        self.assertNotEqual(lines[0], "hello")
        self.assertEqual(lines[1], "hello")

    def test_status_color_code_maps_statuses(self):
        result = self.run_script(
            """
            init_vars
            printf 'ok:%s\\n' "$(status_color_code ok)"
            printf 'built:%s\\n' "$(status_color_code built)"
            printf 'fail:%s\\n' "$(status_color_code 'FAIL (deploy)')"
            printf 'skip:%s\\n' "$(status_color_code skip)"
            printf 'rollback:%s\\n' "$(status_color_code 'rolled back')"
            """
        )
        lines = result.stdout.splitlines()
        green = lines[0].split(":", 1)[1]
        red = lines[2].split(":", 1)[1]
        gray = lines[3].split(":", 1)[1]
        self.assertEqual(lines[1].split(":", 1)[1], green)
        self.assertEqual(lines[4].split(":", 1)[1], gray)
        self.assertNotEqual(green, red)
        self.assertNotEqual(green, gray)
        self.assertNotEqual(red, gray)

class TestNamedRouteSelection(NixbotScriptMixin, unittest.TestCase):
    CF_PROXY = "cloudflared access ssh --hostname %h"

    @staticmethod
    def _merge(base, override):
        if isinstance(base, dict) and isinstance(override, dict):
            merged = dict(base)
            for key, value in override.items():
                merged[key] = TestNamedRouteSelection._merge(merged.get(key), value)
            return merged
        return override

    def _config(self):
        return {
            "hosts": {
                "controller": {
                    "target": "10.0.0.20",
                    "resourceId": "managed-controller",
                    "proxyJump": "edge",
                },
                "edge": {
                    "target": "10.0.0.10",
                    "routes": {
                        "cf": {
                            "target": "edge.example",
                            "port": 2222,
                            "proxyCommand": self.CF_PROXY,
                        },
                        "ts": "edge",
                    },
                },
            },
            "config": {},
        }

    def _normalize(
        self,
        base,
        *,
        request="auto",
        kind="developer",
        aliases=(),
        override=None,
        override_active=None,
        check=True,
    ):
        override = override or {}
        if override_active is None:
            override_active = int(bool(override))
        merged = self._merge(base, override) if override_active else base
        return self.run_script(
            r"""
            NIXBOT_EXECUTOR_KIND="${TEST_KIND}"
            NIXBOT_ROUTE_REQUEST="${TEST_ROUTE}"
            if [ "${TEST_ROUTE}" = auto ]; then
              NIXBOT_ROUTE_EXPLICIT=0
            else
              NIXBOT_ROUTE_EXPLICIT=1
            fi
            NIXBOT_ROUTE_SOURCE_HINT=cli
            read -r -a CURRENT_HOST_IDENTITY_ALIASES <<<"${TEST_ALIASES}"
            CURRENT_HOST_ALIASES=(spoofed.example)
            CURRENT_HOST_ADDRESSES=(10.0.0.20)
            configure_deploy_hosts \
              "${TEST_CONFIG}" "${TEST_BASE}" "${TEST_OVERRIDE}" "${TEST_OVERRIDE_ACTIVE}"
            """,
            env={
                "TEST_KIND": kind,
                "TEST_ROUTE": request,
                "TEST_ALIASES": " ".join(aliases),
                "TEST_CONFIG": json.dumps(merged),
                "TEST_BASE": json.dumps(base),
                "TEST_OVERRIDE": json.dumps(override),
                "TEST_OVERRIDE_ACTIVE": str(override_active),
            },
            check=check,
        )

    def test_auto_route_matrix_is_exhaustive(self):
        base = self._config()
        cases = []
        for kind in ("developer", "managed"):
            for request in ("auto", "default", "cf", "ts"):
                for override_route in (None, "auto", "default", "cf", "ts"):
                    if kind == "managed" and override_route is not None:
                        continue
                    override = (
                        {"config": {"route": override_route}}
                        if override_route is not None
                        else {}
                    )
                    result = self._normalize(
                        base,
                        request=request,
                        kind=kind,
                        aliases=("managed-controller",) if kind == "managed" else (),
                        override=override,
                    )
                    hosts = json.loads(result.stdout)
                    edge = hosts["edge"]
                    if request != "auto":
                        active = request
                        source = "cli"
                    elif override_route in ("default", "cf", "ts"):
                        active = override_route
                        source = "override"
                    elif kind == "managed":
                        active = "default"
                        source = "managed-self"
                    else:
                        active = "cf"
                        source = "developer"
                    cases.append((kind, request, override_route, active, source))
                    self.assertEqual(active, edge["routing"]["active"])
                    self.assertEqual(source, edge["routing"]["source"])
                    expected_target = {
                        "default": "10.0.0.10",
                        "cf": "edge.example",
                        "ts": "edge",
                    }[active]
                    self.assertEqual(expected_target, edge["target"])
        self.assertEqual(24, len(cases))

    def test_no_override_is_file_scoped_only(self):
        result = self.run_script(
            r"""
            init_vars
            ACTION=deploy
            NIXBOT_CONFIG_OVERRIDE_PATH=/tmp/operator.override.nix
            parse_args --no-override --route=cf
            printf '%s|%s|%s\n' \
              "${NIXBOT_CONFIG_OVERRIDE_PATH}" \
              "${SKIP_CONFIG_OVERRIDE}" \
              "${NIXBOT_ROUTE_REQUEST}"
            """
        )
        self.assertEqual("|1|cf", result.stdout.strip())

        normalized = json.loads(
            self._normalize(
                self._config(),
                request="auto",
                override={
                    "config": {"route": "default"},
                    "hosts": {
                        "edge": {
                            "routes": {"cf": {"target": "ignored.example"}}
                        }
                    },
                },
                override_active=0,
            ).stdout
        )
        self.assertEqual("cf", normalized["edge"]["routing"]["active"])
        self.assertEqual("developer", normalized["edge"]["routing"]["source"])

    def test_overlay_paths_bind_to_the_invocation_cwd(self):
        invocation = self.work_dir / "invocation"
        invocation.mkdir()
        config = invocation / "hosts.nix"
        config.write_text("{}\n", encoding="utf-8")
        first = invocation / "first.override.nix"
        second = invocation / "second.override.nix"
        env_override = invocation / "env.override.nix"
        for path in (first, second, env_override):
            path.write_text("{}\n", encoding="utf-8")

        result = self.run_script(
            r"""
            cd "${TEST_INVOCATION}"
            init_vars
            ACTION=deploy
            parse_args --config-override first.override.nix \
              --config "${TEST_CONFIG}" --config-override=second.override.nix \
              --repo-path mirror
            printf '%s\n%s\n' "${NIXBOT_CONFIG_OVERRIDE_PATH}" "${REPO_ROOT}"
            """,
            env={
                "TEST_INVOCATION": str(invocation),
                "TEST_CONFIG": str(config),
                "ABIRD_HOST_MANAGER_CONFIG_OVERRIDE": "env.override.nix",
            },
        )
        self.assertEqual([str(second), str(invocation / "mirror")], result.stdout.splitlines())

    def test_reexec_pins_implicit_sibling_and_absence(self):
        invocation = self.work_dir / "invocation"
        other = self.work_dir / "other"
        invocation.mkdir()
        other.mkdir()
        config = invocation / "hosts.nix"
        sibling = invocation / "hosts.override.nix"
        config.write_text("{}\n", encoding="utf-8")
        sibling.write_text("{}\n", encoding="utf-8")
        repo_script = self.work_dir / "repo-script.sh"
        repo_script.write_text("#!/usr/bin/env bash\n", encoding="utf-8")

        present = self.run_script(
            r"""
            cd "${TEST_INVOCATION}"
            repo_worktree_script_path() { printf '%s\n' "${TEST_REPO_SCRIPT}"; }
            exec() { printf 'exec %s\n' "$*"; }
            init_vars
            ACTION=deploy
            REEXEC_FROM_REPO=1
            parse_args --config "${TEST_CONFIG}"
            pin_selected_config_override
            cd "${TEST_OTHER}"
            printf 'selected=%s\n' "$(selected_config_override_path "${NIXBOT_CONFIG_PATH}")"
            reexec_repo_script_if_needed deploy --config "${TEST_CONFIG}"
            """,
            env={
                "TEST_INVOCATION": str(invocation),
                "TEST_OTHER": str(other),
                "TEST_CONFIG": str(config),
                "TEST_REPO_SCRIPT": str(repo_script),
            },
        )
        lines = present.stdout.splitlines()
        self.assertEqual(f"selected={sibling}", lines[0])
        self.assertTrue(lines[1].endswith(f"--config-override {sibling}"), lines[1])

        sibling.unlink()
        absent = self.run_script(
            r"""
            cd "${TEST_INVOCATION}"
            repo_worktree_script_path() { printf '%s\n' "${TEST_REPO_SCRIPT}"; }
            exec() { printf 'exec %s\n' "$*"; }
            init_vars
            ACTION=deploy
            REEXEC_FROM_REPO=1
            parse_args --config "${TEST_CONFIG}"
            pin_selected_config_override
            printf '{}\n' >"${TEST_SIBLING}"
            cd "${TEST_OTHER}"
            printf 'selected=%s\n' "$(selected_config_override_path "${NIXBOT_CONFIG_PATH}")"
            reexec_repo_script_if_needed deploy --config "${TEST_CONFIG}"
            """,
            env={
                "TEST_INVOCATION": str(invocation),
                "TEST_OTHER": str(other),
                "TEST_CONFIG": str(config),
                "TEST_SIBLING": str(sibling),
                "TEST_REPO_SCRIPT": str(repo_script),
            },
        )
        lines = absent.stdout.splitlines()
        self.assertEqual("selected=", lines[0])
        self.assertTrue(lines[1].endswith("--no-override"), lines[1])

    def test_route_flag_and_environment_are_validated(self):
        result = self.run_script(
            r"""
            NIXBOT_ROUTE=default
            init_vars
            ACTION=deploy
            parse_args --route cf
            printf '%s|%s\n' "${NIXBOT_ROUTE_REQUEST}" "${NIXBOT_ROUTE_SOURCE_HINT}"
            """
        )
        self.assertEqual("cf|cli", result.stdout.strip())

        dependencies = self.run_script(
            r"""
            printf '%s\n' "${NIXBOT_RUNTIME_COMMANDS[@]}"
            """
        )
        self.assertTrue(
            {"awk", "getent", "hostname", "ip"}.issubset(
                set(dependencies.stdout.splitlines())
            )
        )

        repo_path = self.run_script(
            'NIXBOT_REPO_PATH=/tmp/repo\ninit_vars\nprintf "%s\\n" "$NIXBOT_EXECUTOR_KIND"\n'
        )
        self.assertEqual("developer", repo_path.stdout.strip())
        controller = self.run_script(
            'ABIRD_HOST_MANAGER_CONTROLLER_EXECUTION=1\ninit_vars\nprintf "%s\\n" "$NIXBOT_EXECUTOR_KIND"\n'
        )
        self.assertEqual("managed", controller.stdout.strip())

        for body, message in (
            ("NIXBOT_ROUTE=sideways\ninit_vars\nACTION=deploy\nparse_args\n", "auto|default|cf|ts"),
            ("init_vars\nACTION=deploy\nparse_args --route=sideways\n", "auto|default|cf|ts"),
        ):
            invalid = self.run_script(body, check=False)
            self.assertNotEqual(0, invalid.returncode)
            self.assertIn(message, invalid.stderr)

    def test_routes_cf_requires_complete_target(self):
        cases = (
            ({"routes": {"cf": {}}}, "target is required"),
            ({"routes": {"cf": {"target": ""}}}, "non-empty string"),
            ({"routes": {"cf": False}}, "must be a string or attrset"),
        )
        for host_fragment, message in cases:
            with self.subTest(host_fragment=host_fragment):
                config = {"hosts": {"edge": {"target": "10.0.0.1", **host_fragment}}, "config": {}}
                result = self._normalize(config, request="cf", check=False)
                self.assertNotEqual(0, result.returncode)
                self.assertIn("edge", result.stderr)
                self.assertIn(message, result.stderr)

    def test_routes_ts_string_is_a_complete_target_only_route(self):
        hosts = json.loads(self._normalize(self._config(), request="ts").stdout)
        self.assertEqual("edge", hosts["edge"]["target"])
        self.assertNotIn("port", hosts["edge"])
        self.assertNotIn("proxyCommand", hosts["edge"])
        self.assertEqual("edge", hosts["controller"]["routing"]["routeHop"])
        self.assertEqual("ts", hosts["controller"]["routing"]["hops"][0]["selected"])

        for value in ("", False, None):
            with self.subTest(value=value):
                invalid = {
                    "hosts": {
                        "edge": {
                            "target": "10.0.0.1",
                            "routes": {"ts": value},
                        }
                    },
                    "config": {},
                }
                result = self._normalize(invalid, request="ts", check=False)
                self.assertNotEqual(0, result.returncode)
                self.assertIn("routes.ts", result.stderr)

    def test_route_shapes_ports_false_values_and_ownership_are_validated(self):
        cases = (
            ({"hosts": False, "config": {}}, "hosts must be an attrset"),
            ({"hosts": None, "config": {}}, "hosts must be an attrset"),
            ({"hosts": {}, "config": False}, "config must be an attrset"),
            ({"hosts": {}, "config": None}, "config must be an attrset"),
            ({"hosts": {"edge": {}}, "config": {"hostDefaults": False}}, "config.hostDefaults must be an attrset"),
            ({"hosts": {"edge": {}}, "config": {"hostDefaults": None}}, "config.hostDefaults must be an attrset"),
            ({"hosts": {"edge": {"resourceId": False}}, "config": {}}, "resourceId must be a non-empty string"),
            ({"hosts": {"edge": {"groups": False}}, "config": {}}, "groups must be a list"),
            ({"hosts": {"edge": {"groups": None}}, "config": {}}, "groups must be a list"),
            ({"hosts": {"edge": {"target": False}}, "config": {}}, "target must be a non-empty string"),
            ({"hosts": {"edge": {"port": 0}}, "config": {}}, "integer from 1 to 65535"),
            ({"hosts": {"edge": {"routes": {"default": {"target": "x"}}}}, "config": {}}, "implicit default route"),
            ({"hosts": {"edge": {"routes": {"vpn": {"target": "x"}}}}, "config": {}}, "supports only cf and ts"),
            ({"hosts": {"edge": {"nixbotConfig": False}}, "config": {}}, "nixbotConfig must be an attrset"),
            ({"hosts": {"edge": {"route": {"selected": "default"}}}, "config": {}}, "normalized routing state"),
            ({"hosts": {"edge": {}}, "config": {"route": "default"}}, "tracked config.route is forbidden"),
        )
        for config, message in cases:
            with self.subTest(message=message):
                result = self._normalize(config, request="default", check=False)
                self.assertNotEqual(0, result.returncode)
                self.assertIn(message, result.stderr)

        managed_override = self._normalize(
            self._config(),
            kind="managed",
            aliases=("managed-controller",),
            override={"config": {"route": "cf"}},
            check=False,
        )
        self.assertNotEqual(0, managed_override.returncode)
        self.assertIn("direct developer", managed_override.stderr)

        managed_credentials = self._normalize(
            self._config(),
            kind="managed",
            aliases=("managed-controller",),
            override={"config": {"hostDefaults": {"operatorUser": "pvl"}}},
            check=False,
        )
        self.assertNotEqual(0, managed_credentials.returncode)
        self.assertIn("direct developer", managed_credentials.stderr)

    def test_managed_auto_identity_uses_exact_tracked_names_only(self):
        base = self._config()
        false_self = self._normalize(base, kind="managed", aliases=("not-managed",), check=False)
        self.assertNotEqual(0, false_self.returncode)
        self.assertIn("does not match any tracked host", false_self.stderr)

        fqdn_collision = self._normalize(
            {"hosts": {"node.site-b": {}}, "config": {}},
            kind="managed",
            aliases=("node.site-a",),
            check=False,
        )
        self.assertNotEqual(0, fqdn_collision.returncode)
        self.assertIn("does not match any tracked host", fqdn_collision.stderr)

        matched = json.loads(
            self._normalize(
                base,
                kind="managed",
                aliases=("managed-controller",),
            ).stdout
        )
        self.assertEqual("default", matched["controller"]["routing"]["active"])
        self.assertEqual("controller", matched["controller"]["routing"]["self"])

        key_wins = self._config()
        key_wins["hosts"]["managed-controller"] = {"target": "10.0.0.21"}
        resolved = json.loads(
            self._normalize(
                key_wins,
                kind="managed",
                aliases=("managed-controller",),
            ).stdout
        )
        self.assertEqual(
            "managed-controller",
            resolved["controller"]["routing"]["self"],
        )

        colliding_developer = json.loads(
            self._normalize(
                base,
                kind="developer",
                aliases=("managed-controller",),
            ).stdout
        )
        self.assertEqual("cf", colliding_developer["controller"]["routing"]["active"])
        self.assertEqual("developer", colliding_developer["controller"]["routing"]["source"])

        ambiguous_base = {
            "hosts": {
                "a": {"resourceId": "same"},
                "b": {"resourceId": "same"},
            },
            "config": {},
        }
        ambiguous = self._normalize(
            ambiguous_base,
            kind="managed",
            aliases=("same",),
            check=False,
        )
        self.assertNotEqual(0, ambiguous.returncode)
        self.assertIn("a, b", ambiguous.stderr)

    def test_explicit_route_bypasses_managed_identity(self):
        for route in ("default", "cf", "ts"):
            with self.subTest(route=route):
                result = self._normalize(
                    self._config(),
                    request=route,
                    kind="managed",
                    aliases=(),
                )
                hosts = json.loads(result.stdout)
                self.assertEqual(route, hosts["edge"]["routing"]["active"])
                self.assertEqual("cli", hosts["edge"]["routing"]["source"])

        ineffective = self._normalize(
            {"hosts": {"internal": {"target": "10.0.0.1"}}, "config": {}},
            request="cf",
            check=False,
        )
        self.assertNotEqual(0, ineffective.returncode)
        self.assertIn("does not affect any host path", ineffective.stderr)

        unrelated = {
            "hosts": {
                "internal": {"target": "10.0.0.1"},
                "public": {
                    "target": "10.0.0.2",
                    "routes": {"cf": {"target": "public.example"}},
                },
            },
            "config": {},
        }
        normalized = self._normalize(unrelated, request="cf").stdout
        selected = self.run_script(
            r'''
            NIXBOT_ROUTE_REQUEST=cf
            NIXBOT_HOSTS_JSON="${TEST_HOSTS}"
            validate_explicit_named_route_selection '["internal"]'
            ''',
            env={"TEST_HOSTS": normalized},
            check=False,
        )
        self.assertNotEqual(0, selected.returncode)
        self.assertIn("selected host path", selected.stderr)

    def test_recursive_route_fallback_uses_route_specific_transport(self):
        hosts = json.loads(self._normalize(self._config(), request="cf").stdout)
        self.assertEqual("default", hosts["controller"]["routing"]["selected"])
        self.assertTrue(hosts["controller"]["routing"]["fallback"])
        self.assertEqual("edge", hosts["controller"]["routing"]["routeHop"])
        self.assertEqual("cf", hosts["edge"]["routing"]["selected"])
        self.assertEqual("2222", hosts["edge"]["port"])
        self.assertNotIn("proxyJump", hosts["edge"])
        self.assertEqual(self.CF_PROXY, hosts["edge"]["proxyCommand"])

        route_specific_jump = {
            "hosts": {
                "app": {
                    "target": "10.0.0.3",
                    "proxyJump": "internal",
                    "routes": {
                        "cf": {
                            "target": "app.cf",
                            "proxyJump": "edge",
                        }
                    },
                },
                "internal": {"target": "10.0.0.2"},
                "edge": {
                    "target": "10.0.0.1",
                    "routes": {"cf": {"target": "edge.cf"}},
                },
            },
            "config": {},
        }
        routed = json.loads(self._normalize(route_specific_jump, request="cf").stdout)
        self.assertEqual("edge", routed["app"]["proxyJump"])
        self.assertEqual("app.cf", routed["app"]["target"])

        atomic = json.loads(
            self._normalize(
                self._config(),
                request="cf",
                override={
                    "hosts": {
                        "edge": {
                            "routes": {
                                "cf": {"target": "override.example"}
                            }
                        }
                    }
                },
            ).stdout
        )
        self.assertEqual("override.example", atomic["edge"]["target"])
        self.assertNotIn("proxyCommand", atomic["edge"])
        self.assertNotIn("port", atomic["edge"])

        switched = json.loads(
            self._normalize(
                self._config(),
                request="cf",
                override={
                    "hosts": {
                        "edge": {
                            "routes": {
                                "cf": {
                                    "target": "override.example",
                                    "proxyJump": "jump",
                                }
                            }
                        },
                        "jump": {},
                    }
                },
            ).stdout
        )
        self.assertEqual("jump", switched["edge"]["proxyJump"])
        self.assertNotIn("proxyCommand", switched["edge"])

        masked_invalid = self._normalize(
            {
                "hosts": {
                    "edge": {
                        "routes": {
                            "cf": {
                                "target": "tracked.example",
                                "proxyJump": "missing",
                            }
                        }
                    }
                },
                "config": {},
            },
            request="cf",
            override={
                "hosts": {
                    "edge": {
                        "routes": {
                            "cf": {"target": "override.example"}
                        }
                    }
                }
            },
            check=False,
        )
        self.assertNotEqual(0, masked_invalid.returncode)
        self.assertIn("unknown host missing", masked_invalid.stderr)

        for config, message in (
            (
                {"hosts": {"a": {"routes": {"cf": {"target": "x", "proxyJump": "missing"}}}}, "config": {}},
                "unknown host missing",
            ),
            (
                {
                    "hosts": {
                        "a": {"routes": {"cf": {"target": "a", "proxyJump": "b"}}},
                        "b": {"routes": {"cf": {"target": "b", "proxyJump": "a"}}},
                    },
                    "config": {},
                },
                "a -> b -> a",
            ),
        ):
            failed = self._normalize(config, request="default", check=False)
            self.assertNotEqual(0, failed.returncode)
            self.assertIn(message, failed.stderr)

        fixture = json.loads(
            (self.repo_root / "pkgs/tools/abird-host-manager/tests/fixtures/named-routes.json")
            .read_text(encoding="utf-8")
        )
        self.assertEqual(2, fixture["schemaVersion"])
        for case in fixture["cases"]:
            with self.subTest(shared_route_fixture=case["name"]):
                routed = json.loads(
                    self._normalize(case["inventory"], request=case["request"]).stdout
                )
                for host, expected in case["expected"].items():
                    self.assertEqual(expected["target"], routed[host]["target"])
                    self.assertEqual(
                        expected["selected"], routed[host]["routing"]["selected"]
                    )
                    self.assertEqual(
                        expected["fallback"], routed[host]["routing"]["fallback"]
                    )
                    for field in ("proxyJump", "proxyCommand"):
                        if field in expected:
                            self.assertEqual(expected[field], routed[host].get(field))

    def test_routing_failure_hints_name_route_fixes(self):
        cf = self.run_script(
            r"""
            NIXBOT_EXECUTOR_KIND=developer
            NIXBOT_HOSTS_JSON='{"edge":{"target":"edge.example","routing":{"active":"cf","selected":"cf","source":"cli","fallback":false,"effective":true,"routeHop":"edge"}}}'
            host_routing_failure_hint edge
            """
        )
        self.assertIn("cf via edge.example (--route)", cf.stderr)
        self.assertIn("--route=default", cf.stderr)
        self.assertIn('config.route = "default"', cf.stderr)

        unavailable = self.run_script(
            r"""
            NIXBOT_HOSTS_JSON='{"edge":{"target":"10.0.0.1","routing":{"active":"cf","selected":"default","source":"cli","fallback":true,"effective":false}}}'
            host_routing_failure_hint edge
            """
        )
        self.assertIn("route cf is unavailable", unavailable.stderr)

        classifier = self.run_script(
            r"""
            for text in \
              "ssh: connect to host x port 22: Connection refused" \
              "Connection closed by remote host" \
              "Host key verification failed." \
              "error: No space left on device"; do
              host_probe_output_suggests_routing "${text}" && printf 'hint\n' || printf 'silent\n'
            done
            """
        )
        self.assertEqual(["hint", "hint", "silent", "silent"], classifier.stdout.splitlines())

    def test_list_hosts_keeps_target_and_appends_only_proxy(self):
        config_path = self.work_dir / "hosts.nix"
        config_path.write_text("{}\n", encoding="utf-8")
        config = self._config()
        result = self.run_script(
            r"""
            init_vars
            NIXBOT_EXECUTOR_KIND=developer
            NIXBOT_ROUTE_REQUEST=cf
            NIXBOT_ROUTE_EXPLICIT=1
            NIXBOT_ROUTE_SOURCE_HINT=cli
            NIXBOT_CONFIG_PATH="${TEST_CONFIG_PATH}"
            load_deploy_config_bundle() {
              jq -cn --argjson config "${TEST_CONFIG}" \
                '{config:$config,base:$config,override:{},overrideActive:0}'
            }
            load_all_hosts_json() { printf '%s\n' '["controller"]'; }
            run_list_hosts_action
            """,
            env={
                "TEST_CONFIG_PATH": str(config_path),
                "TEST_CONFIG": json.dumps(config),
            },
        )
        self.assertEqual(
            "  - controller (target: 10.0.0.20) via edge\n",
            result.stderr.split("Hosts:\n", 1)[1],
        )

    def test_named_hop_renders_effective_cloudflared_egress(self):
        hosts = json.loads(self._normalize(self._config(), request="cf").stdout)
        result = self.run_script(
            r"""
            NIXBOT_HOSTS_JSON="${TEST_HOSTS}"
            host_routing_line controller
            host_routing_line edge
            """,
            env={"TEST_HOSTS": json.dumps(hosts)},
        )
        self.assertEqual(
            [
                "  routing: cf via 10.0.0.20 through edge + cloudflared (fallback to default; --route)",
                "  routing: cf via edge.example + cloudflared (--route)",
            ],
            result.stdout.splitlines(),
        )

    def test_route_jump_and_command_conflict_fails(self):
        for host in (
            {"target": "x", "proxyJump": "jump", "proxyCommand": "proxy"},
            {
                "target": "x",
                "routes": {
                    "cf": {
                        "target": "y",
                        "proxyJump": "jump",
                        "proxyCommand": "proxy",
                    }
                },
            },
        ):
            config = {"hosts": {"app": host, "jump": {}}, "config": {}}
            failed = self._normalize(config, request="default", check=False)
            self.assertNotEqual(0, failed.returncode)
            self.assertIn("cannot define both proxyJump and proxyCommand", failed.stderr)

        valid = {
            "hosts": {
                "app": {
                    "target": "10.0.0.2",
                    "proxyJump": "jump",
                    "routes": {
                        "cf": {
                            "target": "app.example",
                            "proxyCommand": self.CF_PROXY,
                        }
                    },
                },
                "jump": {},
            },
            "config": {},
        }
        routed = json.loads(self._normalize(valid, request="cf").stdout)
        self.assertNotIn("proxyJump", routed["app"])
        self.assertIn("proxyCommand", routed["app"])

    def test_route_identity_uses_tracked_base_only(self):
        base = {"hosts": {}, "config": {}}
        override = {
            "hosts": {"local": {"resourceId": "managed-controller"}},
            "config": {},
        }
        failed = self._normalize(
            base,
            kind="managed",
            aliases=("managed-controller",),
            override=override,
            check=False,
        )
        self.assertNotEqual(0, failed.returncode)
        self.assertIn("direct developer execution", failed.stderr)

        tracked = self._config()
        rejected = self._normalize(
            tracked,
            kind="managed",
            aliases=("managed-controller",),
            override={"hosts": {"local": {"resourceId": "managed-controller"}}},
            check=False,
        )
        self.assertNotEqual(0, rejected.returncode)
        self.assertIn("direct developer execution", rejected.stderr)

    def test_run_banner_reports_named_route_decision(self):
        result = self.run_script(
            r"""
            NIXBOT_ROUTE_REQUEST=auto
            NIXBOT_ROUTE_ACTIVE=default
            NIXBOT_ROUTE_SOURCE=managed-self
            NIXBOT_ROUTE_SELF=controller
            log_routing_context
            NIXBOT_ROUTE_ACTIVE=cf
            NIXBOT_ROUTE_SOURCE=developer
            NIXBOT_ROUTE_SELF=
            log_routing_context
            NIXBOT_ROUTE_REQUEST=cf
            NIXBOT_ROUTE_SOURCE=cli
            log_routing_context
            NIXBOT_ROUTE_ACTIVE=
            log_routing_context
            """
        )
        self.assertEqual(
            [
                "Route: default (auto: managed self=controller)",
                "Route: cf (auto: developer)",
                "Route: cf (--route)",
            ],
            result.stderr.splitlines(),
        )

    def test_no_cf_route_falls_back_without_changing_global_route(self):
        config = {"hosts": {"plain": {"target": "10.0.0.1"}}, "config": {}}
        hosts = json.loads(self._normalize(config, request="auto").stdout)
        routing = hosts["plain"]["routing"]
        self.assertEqual("cf", routing["active"])
        self.assertEqual("default", routing["selected"])
        self.assertTrue(routing["fallback"])
        self.assertFalse(routing["effective"])
        self.assertNotIn("routeHop", routing)

    def test_copy_routing_hint_requires_transport_loss(self):
        body = r"""
        init_vars
        PREP_DEPLOY_LOCAL_EXEC=0
        PREP_DEPLOY_SSH_TARGET="ssh://nixbot@10.0.0.10"
        PREP_DEPLOY_NIX_SSHOPTS=""
        PREP_USING_BOOTSTRAP_FALLBACK=0
        DRY_RUN=0
        NIXBOT_HOSTS_JSON='{"guest":{"target":"10.0.0.10","routing":{"active":"cf","selected":"default","source":"developer","fallback":true,"effective":false}}}'
        NIXBOT_TRANSPORT_RETRY_ATTEMPTS=1
        format_ssh_store_uri() { printf '%s\n' "$1"; }
        stop_remote_build_heartbeat() { :; }
        start_remote_build_heartbeat() { :; }
        ensure_remote_build_output_available() { return 0; }
        run_nix_with_optional_sshopts() {
          printf '%s\n' "${TEST_COPY_STDERR}" >&2
          return 255
        }
        set +e
        copy_system_path_from_local_to_prepared_target guest /nix/store/example
        printf 'local-rc=%s\n' "$?"
        copy_system_path_from_build_cache_via_local_to_prepared_target guest /nix/store/example http://cache ""
        printf 'relay-rc=%s\n' "$?"
        """
        env = {
            "TEST_COPY_STDERR": "error: writing to file: No space left on device",
            "NIXBOT_TMP_DIR": str(self.work_dir / "tmp"),
            "NIXBOT_DIAG_DIR": str(self.work_dir / "diag"),
        }
        (self.work_dir / "tmp").mkdir(exist_ok=True)
        (self.work_dir / "diag").mkdir(exist_ok=True)
        disk_full = self.run_script(body, env=env)
        self.assertNotIn("cannot reach guest", disk_full.stderr)

        env["TEST_COPY_STDERR"] = "Connection closed by remote host"
        transport = self.run_script(body, env=env)
        self.assertEqual(2, transport.stderr.count("cannot reach guest"))

    def test_config_override_flag_and_env_survive_config_selection(self):
        explicit = self.work_dir / "operator.override.nix"
        explicit.write_text("{}\n", encoding="utf-8")
        other = self.work_dir / "other.nix"
        other.write_text("{}\n", encoding="utf-8")

        flagged = self.run_script(
            r"""
            init_vars
            ACTION=deploy
            parse_args --config-override "${TEST_EXPLICIT}" --config "${TEST_OTHER}"
            printf '%s\n' "${NIXBOT_CONFIG_OVERRIDE_PATH}"
            """,
            env={"TEST_EXPLICIT": str(explicit), "TEST_OTHER": str(other)},
        )
        self.assertEqual(str(explicit), flagged.stdout.strip())

        from_env = self.run_script(
            r"""
            init_vars
            ACTION=deploy
            parse_args --config "${TEST_OTHER}"
            printf '%s\n' "${NIXBOT_CONFIG_OVERRIDE_PATH}"
            """,
            env={
                "TEST_OTHER": str(other),
                "NIXBOT_CONFIG_OVERRIDE_PATH": str(explicit),
            },
        )
        self.assertEqual(str(explicit), from_env.stdout.strip())

        managed = self.run_script(
            r'''
            init_vars
            NIXBOT_EXECUTOR_KIND=managed
            CONFIG_OVERRIDE_EXPLICIT=1
            NIXBOT_CONFIG_OVERRIDE_PATH="${TEST_EXPLICIT}"
            reject_managed_config_override
            ''',
            env={"TEST_EXPLICIT": str(explicit)},
            check=False,
        )
        self.assertNotEqual(0, managed.returncode)
        self.assertIn("direct developer execution", managed.stderr)

        conflict = self.run_script(
            f'init_vars\nACTION=deploy\nparse_args --ci-trigger --config-override "{explicit}"\n',
            check=False,
        )
        self.assertNotEqual(0, conflict.returncode)
        self.assertIn("tracked inventory only", conflict.stderr)

    def test_ci_and_completion_keep_route_context_process_local(self):
        config = {
            "hosts": {
                "controller": {
                    "target": "10.0.0.20",
                    "resourceId": "ci",
                    "proxyJump": "edge",
                },
                "edge": {
                    "target": "10.0.0.10",
                    "routes": {
                        "cf": {
                            "target": "edge.example",
                            "proxyCommand": self.CF_PROXY,
                        }
                    },
                },
            },
            "config": {"ci": {"host": "ci"}},
        }
        config_path = self.work_dir / "hosts.nix"
        config_path.write_text("{}\n", encoding="utf-8")
        ci = self.run_script(
            r"""
            init_vars
            NIXBOT_CONFIG_PATH="${TEST_CONFIG_PATH}"
            ACTION=deploy
            normalize_host_action
            parse_args --ci-trigger --route=cf --hosts controller
            SHA=abcdef0
            CI_TRIGGER_USER=ci-user
            load_deploy_config_bundle() {
              jq -cn --argjson config "${TEST_CONFIG}" \
                '{config:$config,base:$config,override:{},overrideActive:0}'
            }
            configure_ci_trigger_ssh_opts() {
              printf 'connection=%s|%s|%s\n' \
                "${CI_TRIGGER_INVENTORY_HOST}" "${CI_TRIGGER_HOST}" \
                "$(jq -r '.node' <<<"${CI_TRIGGER_PROXY_CHAIN}")"
              CI_TRIGGER_SSH_OPTS=()
            }
            encode_ssh_command_args() { printf '%s\n' "$*"; }
            ssh() { printf 'ssh=%s\n' "$*"; }
            run_ci_trigger
            """,
            env={
                "TEST_CONFIG": json.dumps(config),
                "TEST_CONFIG_PATH": str(config_path),
            },
        )
        self.assertIn("connection=controller|10.0.0.20|edge", ci.stdout)
        remote = next(line for line in ci.stdout.splitlines() if line.startswith("ssh="))
        self.assertIn("--no-override", remote)
        self.assertNotIn("--route", remote)
        self.assertNotIn("config-override", remote)

        completion = self.repo_root / "pkgs/tools/nixbot/nixbot.bash"
        completed = self.run_script(
            f"""
            source <(sed '$d' {completion})
            COMP_WORDS=(nixbot deploy --config first.nix --config-override one.nix --config=second.nix --route cf --no-override '')
            COMP_CWORD=10
            context=()
            _nixbot_inventory_context_args context
            printf 'context:'
            printf '<%s>' "${{context[@]}}"
            printf '\n'
            COMP_WORDS=(nixbot deploy --config = split.nix --route = cf '')
            COMP_CWORD=8
            context=()
            _nixbot_inventory_context_args context
            printf 'split-context:'
            printf '<%s>' "${{context[@]}}"
            printf '\n'
            COMP_WORDS=(nixbot deploy --known-hosts --config-override=literal --route ts '')
            COMP_CWORD=6
            context=()
            _nixbot_inventory_context_args context
            printf 'shielded-context:'
            printf '<%s>' "${{context[@]}}"
            printf '\n'
            COMP_WORDS=(nixbot deploy --config-override one.nix --ci-trigger '')
            COMP_CWORD=5
            context=()
            _nixbot_inventory_context_args context
            printf 'ci-context:'
            printf '<%s>' "${{context[@]}}"
            printf '\n'
            _nixbot_compgen_words() {{ printf '%s|%s|%s\n' "$1" "$2" "${{3:-}}"; }}
            COMP_WORDS=(nixbot deploy --route=t)
            COMP_CWORD=2
            _nixbot
            """
        )
        self.assertIn(
            "context:<--config><second.nix><--no-override><--route><cf>",
            completed.stdout,
        )
        self.assertIn(
            "split-context:<--config><split.nix><--route><cf>",
            completed.stdout,
        )
        self.assertIn("shielded-context:<--route><ts>", completed.stdout)
        self.assertIn("ci-context:<--no-override>", completed.stdout)
        self.assertIn("t|auto default cf ts|--route=", completed.stdout)


if __name__ == "__main__":
    unittest.main()
