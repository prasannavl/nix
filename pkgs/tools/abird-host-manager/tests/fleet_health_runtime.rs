use std::collections::{BTreeSet, VecDeque};
use std::io;
use std::path::{Path, PathBuf};
use std::time::Duration;

use abird_host_manager::fleet::health::{HealthDecision, HealthEvidence};
use abird_host_manager::fleet::health_runtime::{
    check_managed_health, check_managed_health_with_ignored_system_units,
    check_managed_health_with_progress,
};
use abird_host_manager::fleet::host_runtime::{
    DryRun, HostExecutionTarget, HostRuntime, ProcessOutput, ProcessRequest, ProcessRunner,
};
use abird_host_manager::fleet::system::ResolvedHost;
use abird_host_manager::fleet::transport::{
    HostKeyPolicy, ProcessStatus, ProxyPlan, SshEndpoint, SshRoutePlan, TransportRole,
};
use base64::Engine as _;

#[derive(Default)]
struct FakeRunner {
    outputs: VecDeque<ProcessOutput>,
    requests: Vec<ProcessRequest>,
    waits: Vec<Duration>,
}

impl FakeRunner {
    fn samples(samples: impl IntoIterator<Item = String>) -> Self {
        Self {
            outputs: samples
                .into_iter()
                .map(|stdout| ProcessOutput {
                    status: ProcessStatus::Code(0),
                    stdout,
                    stderr: String::new(),
                    skipped: false,
                })
                .collect(),
            ..Self::default()
        }
    }
}

impl ProcessRunner for FakeRunner {
    fn run(&mut self, request: &ProcessRequest) -> io::Result<ProcessOutput> {
        self.requests.push(request.clone());
        Ok(self
            .outputs
            .pop_front()
            .expect("unexpected collector invocation"))
    }

    fn run_with_timeout(
        &mut self,
        request: &ProcessRequest,
        _timeout: Duration,
    ) -> io::Result<ProcessOutput> {
        self.run(request)
    }

    fn wait(&mut self, duration: Duration) {
        self.waits.push(duration);
    }
}

const HOLD_LIST_JSON: &str = r#"{"ok":true,"operation":"hold_list","result":{"holds":[{"resource":"service:web","services":[{"scope":"user","user":"app","unit":"app.service"}]}]}}"#;

fn record(kind: &str, fields: &[&str]) -> String {
    let fields = fields
        .iter()
        .map(|field| base64::engine::general_purpose::STANDARD.encode(field))
        .collect::<Vec<_>>()
        .join("\t");
    format!("{kind}\t{fields}\n")
}

fn probe_absent() -> String {
    record("hold-absent", &[])
}

fn probe_response(holds_json: &str) -> String {
    record("hold-response", &[holds_json])
}

fn sample(records: &[String]) -> String {
    [record("status-absent", &[]), records.concat()].concat()
}

fn target_with_local(local: bool) -> HostExecutionTarget {
    let host = ResolvedHost {
        inventory_name: "inventory-node".into(),
        resource: "host:inventory-node".into(),
        target: "ssh-alias.example".into(),
        user: "root".into(),
        port: 22,
        identity_key: None,
        known_hosts: None,
        bootstrap_key: None,
        operator_user: None,
        operator_port: 22,
        operator_key: None,
        age_identity_key: None,
        proxy_jump: None,
        proxy_command: None,
    };
    let endpoint = SshEndpoint::new(
        &host.inventory_name,
        &host.target,
        &host.user,
        host.port,
        TransportRole::Primary,
        None,
    )
    .unwrap();
    HostExecutionTarget::from_resolved(
        &host,
        SshRoutePlan {
            endpoint,
            proxy: ProxyPlan::default(),
            proxy_command: None,
            host_key_policy: HostKeyPolicy::Strict,
        },
        Path::new("/repo"),
        None,
        local,
    )
    .unwrap()
}

fn target() -> HostExecutionTarget {
    target_with_local(false)
}

fn failed(owner: &str, unit: &str) -> String {
    let row = format!("{unit} loaded failed failed private-description");
    if owner.is_empty() {
        record("system-failed", &[&row])
    } else {
        record("user-failed", &[owner, &row])
    }
}

fn transition(owner: &str, unit: &str, state: &str) -> String {
    if owner.is_empty() {
        record("system-transition", &[unit, state, "none"])
    } else {
        record("user-transition", &[owner, unit, state, "600"])
    }
}

fn runtime_with(samples: impl IntoIterator<Item = String>) -> HostRuntime<FakeRunner> {
    HostRuntime::new(
        FakeRunner::samples(samples),
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap()
}

#[test]
fn rollout_markers_report_only_observed_states_without_waiting() {
    let unit = "reader@a:b.service";
    let inventory = BTreeSet::from([unit.to_owned()]);
    for (owner, scope) in [("", "scope=system"), ("app", "user=app")] {
        for mode in ["advisory-unit", "ignore-unit"] {
            for (event, state) in [
                (String::new(), None),
                (transition(owner, unit, "active/running"), None),
                (transition(owner, unit, "inactive/dead"), None),
                (
                    transition(owner, unit, "activating/start-pre"),
                    Some("activating"),
                ),
                (
                    transition(owner, unit, "deactivating/stop"),
                    Some("deactivating"),
                ),
                (
                    transition(owner, unit, "reloading/reload"),
                    Some("reloading"),
                ),
                (transition(owner, unit, "failed/failed"), Some("failed")),
                (failed(owner, unit), Some("failed")),
            ] {
                if mode == "ignore-unit" && state.is_some_and(|s| s != "failed") {
                    continue;
                }
                let observation = sample(&[
                    record("user", &["app", "1000", "active", "ok", "ok"]),
                    record(mode, &[owner, unit]),
                    event.repeat(2),
                ]);
                let mut runtime = runtime_with([probe_absent(), observation]);
                let report = check_managed_health_with_ignored_system_units(
                    &mut runtime,
                    &target(),
                    &inventory,
                )
                .unwrap();
                assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
                let expected: BTreeSet<_> = state
                    .into_iter()
                    .map(|s| format!("{scope} unit={unit} state={s}"))
                    .collect();
                if mode == "advisory-unit" {
                    assert_eq!(report.advisories, expected);
                    assert!(report.rollout_diagnostics.is_empty());
                } else {
                    assert!(report.advisories.is_empty());
                    assert_eq!(
                        report.rollout_diagnostics,
                        expected
                            .iter()
                            .map(|s| format!("health ignored · {s}"))
                            .collect()
                    );
                }
                assert!(report.ignored_system_failures.is_empty());
                assert_eq!(report.attempts, 1);
                assert!(report.readiness_budget.is_none());
                assert!(runtime.into_runner().waits.is_empty());
            }
        }
    }
}

#[test]
fn inventory_and_ignore_markers_leave_normal_settling_intact() {
    let unit = "work.service";
    for owner in ["", "app"] {
        let ignore = record("ignore-unit", &[owner, unit]);
        for (marker, conflict) in [
            (String::new(), false),
            (ignore.clone(), false),
            (ignore + &record("advisory-unit", &[owner, unit]), true),
        ] {
            let clean = sample(&[
                record("user", &["app", "1000", "active", "ok", "ok"]),
                marker,
            ]);
            let settling = format!(
                "{clean}{}{}",
                transition(owner, unit, "activating/start"),
                record("timeout", &["30"])
            );
            let mut runtime = runtime_with([
                probe_absent(),
                settling,
                probe_absent(),
                clean.clone(),
                probe_absent(),
                clean,
            ]);
            let report = check_managed_health_with_ignored_system_units(
                &mut runtime,
                &target(),
                &BTreeSet::from([unit.into()]),
            )
            .unwrap();
            assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
            assert_eq!(report.attempts, 3);
            assert_eq!(runtime.into_runner().waits.len(), 2);
            assert!(report.advisories.is_empty());
            assert_eq!(report.rollout_diagnostics.len(), usize::from(conflict));
            assert!(report.ignored_system_failures.is_empty());
        }
    }
}

#[test]
fn conflicting_markers_fail_closed_even_with_inventory_ignore() {
    let unit = "reader.service";
    for owner in ["", "app"] {
        for (first, second) in [
            ("advisory-unit", "ignore-unit"),
            ("ignore-unit", "advisory-unit"),
        ] {
            for event in [None, Some(failed(owner, unit))] {
                let observation = sample(&[
                    record("user", &["app", "1000", "active", "ok", "ok"]),
                    record(first, &[owner, unit]),
                    record(second, &[owner, unit]),
                    record(first, &[owner, unit]),
                    event.clone().unwrap_or_default(),
                ]);
                let mut runtime = runtime_with([probe_absent(), observation, String::new()]);
                let report = check_managed_health_with_ignored_system_units(
                    &mut runtime,
                    &target(),
                    &BTreeSet::from([unit.into()]),
                )
                .unwrap();
                if event.is_some() {
                    assert!(matches!(
                        report.decision,
                        HealthDecision::ServiceFailure { .. }
                    ));
                } else {
                    assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
                }
                assert!(report.advisories.is_empty());
                let scope = if owner.is_empty() {
                    "scope=system"
                } else {
                    "user=app"
                };
                assert_eq!(
                    report.rollout_diagnostics,
                    event
                        .iter()
                        .map(|_| format!("conflicting rollout markers: {scope} unit={unit}"))
                        .collect()
                );
                assert!(report.ignored_system_failures.is_empty());
                assert!(runtime.into_runner().waits.is_empty());
            }
        }
    }
}

#[test]
fn same_basename_can_have_opposite_policies_in_different_scopes() {
    let unit = "reader.service";
    let observation = sample(&[
        record("user", &["app", "1000", "active", "ok", "ok"]),
        record("advisory-unit", &["", unit]),
        record("ignore-unit", &["app", unit]),
        failed("", unit),
        failed("app", unit),
        failed("", "reader-extra.service"),
    ]);
    let mut runtime = runtime_with([probe_absent(), observation, String::new()]);
    let report = check_managed_health(&mut runtime, &target()).unwrap();
    assert!(matches!(
        report.decision,
        HealthDecision::ServiceFailure { .. }
    ));
    assert_eq!(
        report.advisories,
        BTreeSet::from(["scope=system unit=reader.service state=failed".into()])
    );
    assert_eq!(
        report.rollout_diagnostics,
        BTreeSet::from(["health ignored · user=app unit=reader.service state=failed".into()])
    );
    assert_eq!(
        report.details,
        ["failed system unit: reader-extra.service loaded failed failed private-description"]
    );
}

#[test]
fn missing_protected_snapshots_are_structural_even_with_markers() {
    let unit = "app.service";
    for mode in ["advisory-unit", "ignore-unit"] {
        for held in [true, false] {
            let probe = if held {
                probe_response(HOLD_LIST_JSON)
            } else {
                probe_absent()
            };
            let contract = if held {
                String::new()
            } else {
                record("expected-unit", &["app", unit])
            };
            let observation = sample(&[
                record("user", &["app", "1000", "active", "ok", "ok"]),
                contract,
                record(mode, &["app", unit]),
                failed("app", unit),
                transition("app", unit, "deactivating/stop"),
            ]);
            let mut runtime = runtime_with([probe, observation, String::new()]);
            let report = check_managed_health(&mut runtime, &target()).unwrap();
            assert!(report.decision.requires_generation_rollback());
            assert!(report.advisories.is_empty());
            assert!(report.rollout_diagnostics.is_empty());
        }
    }
}

#[test]
fn rollout_markers_never_mask_other_units_or_explicit_contracts() {
    let failed = "app.service loaded failed failed";
    let failed_user = |user, unit| {
        record(
            "user-failed",
            &[user, &format!("{unit} loaded failed failed")],
        )
    };
    let snapshot = |role, state, sub| {
        record(
            "unit",
            &["app", role, "app.service", "loaded", state, sub, "no", ""],
        )
    };
    for (case, row) in [
        ("system", record("system-failed", &[failed])),
        ("other user", failed_user("other", "app.service")),
        ("timer", failed_user("app", "app.timer")),
        ("path", failed_user("app", "app.path")),
        ("collector", failed_user("app", "collector-ready.target")),
        (
            "expected",
            record("expected-unit", &["app", "app.service"])
                + &snapshot("expected", "active", "running"),
        ),
        ("held", snapshot("held", "inactive", "dead")),
    ] {
        for mode in ["advisory-unit", "ignore-unit"] {
            // Even an earlier healthy expected/held snapshot cannot override a subsequent failed-unit row.
            let probe = if case == "held" {
                probe_response(HOLD_LIST_JSON)
            } else {
                probe_absent()
            };
            let observation = sample(&[
                record("user", &["app", "1000", "active", "ok", "ok"]),
                record("user", &["other", "1001", "active", "ok", "ok"]),
                record(mode, &["app", "app.service"]),
                row.clone(),
                record("user-failed", &["app", failed]),
            ]);
            let mut runtime = HostRuntime::new(
                FakeRunner::samples([probe, observation, String::new()]),
                PathBuf::from("/repo"),
                DryRun::No,
            )
            .unwrap();
            let report = check_managed_health(&mut runtime, &target()).unwrap();
            assert!(
                matches!(report.decision, HealthDecision::ServiceFailure { .. }),
                "{case}"
            );
            let incidental = !matches!(case, "expected" | "held");
            assert_eq!(
                !report.advisories.is_empty(),
                incidental && mode == "advisory-unit",
                "{case}"
            );
            assert_eq!(
                !report.rollout_diagnostics.is_empty(),
                incidental && mode == "ignore-unit",
                "{case}"
            );
        }
    }
}

#[test]
fn ignored_system_unit_does_not_mask_same_name_failed_user_unit() {
    let unit = "same-name.service";
    let system_failure = format!("{unit} loaded failed failed system failure");
    let user_failure = format!("{unit} loaded failed failed user failure");
    let observation = sample(&[
        record("system-failed", &[&system_failure]),
        record("user", &["app", "1000", "active", "ok", "ok"]),
        record("user-failed", &["app", &user_failure]),
    ]);
    let diagnostics = [
        record(
            "failed-status",
            &["user", "app", unit, "start-limit-hit", "exited", "1", "5"],
        ),
        record(
            "failed-log",
            &[
                "user",
                "app",
                unit,
                "controller database schema structure is incompatible",
            ],
        ),
        record(
            "failed-log",
            &["user", "app", unit, "authorization: bearer private-value"],
        ),
    ]
    .concat();
    let mut runtime = HostRuntime::new(
        FakeRunner::samples([probe_absent(), observation, diagnostics]),
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap();
    let report = check_managed_health_with_ignored_system_units(
        &mut runtime,
        &target(),
        &BTreeSet::from([unit.to_owned()]),
    )
    .unwrap();
    assert!(
        matches!(report.decision, HealthDecision::ServiceFailure { ref evidence }
        if evidence.contains(&HealthEvidence::ReportedFailure { scope: "app".into(), detail: user_failure.clone() }))
    );
    assert_eq!(report.ignored_system_failures, [system_failure]);
    assert_eq!(
        report.failure_excerpts,
        [
            "user=app unit=same-name.service result=start-limit-hit exit=exited/1 restarts=5",
            "user=app unit=same-name.service log=controller database schema structure is incompatible",
            "[sensitive output redacted]",
        ]
    );
    assert_eq!(report.attempts, 1);
    assert_eq!(runtime.into_runner().requests.len(), 3);
}

#[test]
fn settling_units_require_stable_health_and_preserve_diagnostics() {
    let first = "first.service loaded failed failed first failure";
    let second = "second.service loaded failed failed second failure";
    let settling = sample(&[
        record("system-failed", &[first]),
        record("advisory-unit", &["app", "reader.service"]),
        record(
            "user-transition",
            &["app", "reader.service", "activating/start-pre", "600"],
        ),
        record("user", &["app", "1000", "active", "ok", "ok"]),
        record("expected-unit", &["app", "app.service"]),
        record(
            "unit",
            &[
                "app",
                "expected",
                "app.service",
                "loaded",
                "activating",
                "start",
                "no",
                "30",
            ],
        ),
    ]);
    let healthy = sample(&[
        record("advisory-unit", &["app", "reader.service"]),
        record(
            "user-failed",
            &["app", "reader.service loaded failed failed details"],
        ),
        record("system-failed", &[second]),
        record("system-failed", &[second]),
        record("user", &["app", "1000", "active", "ok", "ok"]),
        record("expected-unit", &["app", "app.service"]),
        record(
            "unit",
            &[
                "app",
                "expected",
                "app.service",
                "loaded",
                "active",
                "running",
                "no",
                "30",
            ],
        ),
    ]);
    let mut runtime = HostRuntime::new(
        FakeRunner::samples([
            probe_absent(),
            settling,
            probe_absent(),
            healthy.clone(),
            probe_absent(),
            healthy,
        ]),
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap();
    let mut progress = Vec::new();
    let report = check_managed_health_with_progress(
        &mut runtime,
        &target(),
        &BTreeSet::from(["first.service".into(), "second.service".into()]),
        None,
        |attempt, decision, _| progress.push((attempt, decision.clone())),
    )
    .unwrap();
    assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
    assert_eq!(report.ignored_system_failures, [first, second]);
    assert_eq!(
        report.advisories,
        BTreeSet::from([
            "user=app unit=reader.service state=activating".into(),
            "user=app unit=reader.service state=failed".into()
        ])
    );
    assert_eq!(report.attempts, 3);
    assert!(matches!(progress[0], (1, HealthDecision::Settling { .. })));
    assert!(matches!(progress[1], (2, HealthDecision::Settling { .. })));
    assert!(matches!(progress[2], (3, HealthDecision::Healthy { .. })));
    assert!(
        runtime
            .runner()
            .requests
            .iter()
            .all(|request| request.task.name().starts_with("post-switch-health"))
    );
    assert_eq!(
        runtime.into_runner().waits,
        [Duration::from_secs(5), Duration::from_secs(5)]
    );
}

#[test]
fn restarting_user_unit_gets_diagnostics_when_readiness_cannot_settle() {
    for annotated in [true, false] {
        let mut records = vec![
            // Same-name baseline timer must not steal the user-unit diagnostic.
            record(
                "system-transition",
                &["app.service", "activating/start", "timer"],
            ),
            record("user", &["app", "1000", "active", "ok", "ok"]),
            record(
                "user-transition",
                &["app", "app.service", "activating/start-pre", ""],
            ),
        ];
        if annotated {
            records.push(record("timeout", &["1"]));
        }
        let observation = sample(&records);
        let mut samples = vec![probe_absent(), observation.clone()];
        if annotated {
            samples.extend([probe_absent(), observation]);
        }
        samples.push(
            [
                record(
                    "failed-status",
                    &[
                        "user",
                        "app",
                        "app.service",
                        "exit-code",
                        "exited",
                        "1",
                        "48",
                    ],
                ),
                record(
                    "failed-log",
                    &[
                        "user",
                        "app",
                        "app.service",
                        "repository policy replacement requires a newer generation",
                    ],
                ),
            ]
            .concat(),
        );
        let mut runtime = HostRuntime::new(
            FakeRunner::samples(samples),
            PathBuf::from("/repo"),
            DryRun::No,
        )
        .unwrap();
        let report = check_managed_health_with_ignored_system_units(
            &mut runtime,
            &target_with_local(true),
            &BTreeSet::new(),
        )
        .unwrap();
        assert!(matches!(
            report.decision,
            HealthDecision::ServiceFailure { .. }
        ));
        assert_eq!(report.attempts, if annotated { 2 } else { 1 });
        assert_eq!(
            report.failure_excerpts,
            [
                "user=app unit=app.service result=exit-code exit=exited/1 restarts=48",
                "user=app unit=app.service log=repository policy replacement requires a newer generation",
            ]
        );
        let runner = runtime.into_runner();
        assert_eq!(runner.waits.len(), usize::from(annotated));
        let diagnostics = runner.requests.last().unwrap();
        assert_eq!(
            diagnostics.task.name(),
            "post-switch-health-diagnostics-inventory-node"
        );
        assert_eq!(
            &diagnostics.args[diagnostics.args.len() - 3..],
            ["user", "app", "app.service"]
        );
        assert_eq!(runner.requests.len(), if annotated { 5 } else { 3 });
        assert!(runner.outputs.is_empty());
    }
}

#[test]
fn baseline_timer_does_not_trigger_failure_diagnostics_even_with_conflicting_markers() {
    let unit = "timer-work.service";
    for markers in [
        String::new(),
        record("advisory-unit", &["", unit]) + &record("ignore-unit", &["", unit]),
    ] {
        let observation = sample(&[
            markers,
            record("system-transition", &[unit, "activating/start", "timer"]),
        ]);
        let mut runtime = runtime_with([probe_absent(), observation]);
        let report = check_managed_health(&mut runtime, &target_with_local(true)).unwrap();
        assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
        assert!(report.failure_excerpts.is_empty());
        assert!(report.advisories.is_empty());
        assert_eq!(runtime.into_runner().requests.len(), 2);
    }
}

#[test]
fn failed_or_malformed_collectors_stay_hidden_protocol() {
    let cases = [
        ProcessOutput {
            status: ProcessStatus::Code(1),
            stdout: String::new(),
            stderr: "OPENAI_API_KEY=must-not-be-progress".into(),
            skipped: false,
        },
        ProcessOutput {
            status: ProcessStatus::Code(0),
            stdout: "user-failed\tnot-base64\n".into(),
            stderr: String::new(),
            skipped: false,
        },
    ];
    for output in cases {
        let mut runtime = HostRuntime::new(
            FakeRunner {
                outputs: VecDeque::from([
                    ProcessOutput {
                        status: ProcessStatus::Code(0),
                        stdout: probe_absent(),
                        stderr: String::new(),
                        skipped: false,
                    },
                    output,
                ]),
                ..FakeRunner::default()
            },
            PathBuf::from("/repo"),
            DryRun::No,
        )
        .unwrap();
        let mut progress = Vec::new();
        assert!(
            check_managed_health_with_progress(
                &mut runtime,
                &target(),
                &BTreeSet::new(),
                None,
                |attempt, _, _| progress.push(attempt),
            )
            .is_err()
        );
        assert!(progress.is_empty());
        let requests = &runtime.runner().requests;
        assert_eq!(requests.len(), 2);
        assert!(
            requests
                .iter()
                .all(|request| request.task.name().starts_with("post-switch-health"))
        );
    }
}

#[test]
fn explicit_ignore_policy_survives_distinct_inventory_and_transport_names() {
    // Inventory policy resolution belongs to the fleet engine. This exercises
    // its explicit policy handoff through the public remote-health boundary.
    let failure = "ignored.service loaded failed failed ignored failure";
    let runner = FakeRunner::samples([
        probe_absent(),
        sample(&[record("system-failed", &[failure])]),
    ]);
    let mut runtime = HostRuntime::new(runner, PathBuf::from("/repo"), DryRun::No).unwrap();
    let target = target();
    assert_ne!(target.route.endpoint.node, target.route.endpoint.host);
    let report = check_managed_health_with_ignored_system_units(
        &mut runtime,
        &target,
        &BTreeSet::from(["ignored.service".into()]),
    )
    .unwrap();
    assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
    assert_eq!(report.ignored_system_failures, [failure]);
    let requests = runtime.into_runner().requests;
    assert_eq!(requests.len(), 2);
    assert!(
        requests[0]
            .args
            .iter()
            .any(|arg| arg == "root@ssh-alias.example")
    );
}

#[test]
fn held_pairs_reach_the_collector_as_argv_without_jq() {
    let observation = sample(&[
        record("user", &["app", "1000", "active", "ok", "ok"]),
        record(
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
        ),
    ]);
    let mut runtime = HostRuntime::new(
        FakeRunner::samples([probe_response(HOLD_LIST_JSON), observation]),
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap();
    let report = check_managed_health_with_ignored_system_units(
        &mut runtime,
        &target_with_local(true),
        &BTreeSet::new(),
    )
    .unwrap();
    assert!(matches!(report.decision, HealthDecision::Healthy { .. }));
    let requests = runtime.into_runner().requests;
    assert_eq!(requests.len(), 2);
    // The probe transports the raw hold JSON to Rust; the collector then
    // receives each held pair as one argv entry, so `--exclude-unit` and the
    // held snapshot keep working with no target-side jq.
    assert!(
        requests[0]
            .args
            .iter()
            .any(|arg| arg.contains("--json hold list"))
    );
    assert!(requests[1].args.iter().any(|arg| arg == "app\tapp.service"));
    assert!(
        !requests
            .iter()
            .flat_map(|request| request.args.iter())
            .any(|arg| arg.contains("jq"))
    );
}

#[test]
fn hold_probe_error_surfaces_as_a_service_failure() {
    let observation = sample(&[record("user", &["app", "1000", "active", "ok", "ok"])]);
    let mut runtime = HostRuntime::new(
        FakeRunner::samples([record("hold-error", &[]), observation]),
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap();
    let report =
        check_managed_health_with_ignored_system_units(&mut runtime, &target(), &BTreeSet::new())
            .unwrap();
    assert!(matches!(
        report.decision,
        HealthDecision::ServiceFailure { .. }
    ));
}

#[test]
fn failed_hold_probe_stays_hidden_protocol() {
    let mut runtime = HostRuntime::new(
        FakeRunner {
            outputs: VecDeque::from([ProcessOutput {
                status: ProcessStatus::Code(1),
                stdout: String::new(),
                stderr: "OPENAI_API_KEY=must-not-be-progress".into(),
                skipped: false,
            }]),
            ..FakeRunner::default()
        },
        PathBuf::from("/repo"),
        DryRun::No,
    )
    .unwrap();
    let mut progress = Vec::new();
    let error = check_managed_health_with_progress(
        &mut runtime,
        &target(),
        &BTreeSet::new(),
        None,
        |attempt, _, _| progress.push(attempt),
    )
    .unwrap_err();
    assert!(
        !format!("{error:#}").contains("must-not-be-progress"),
        "{error:#}"
    );
    assert!(progress.is_empty());
    let requests = &runtime.runner().requests;
    assert_eq!(requests.len(), 1);
    assert!(
        requests[0]
            .task
            .name()
            .starts_with("post-switch-health-hold")
    );
}
