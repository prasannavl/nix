# Abird Host Manager Output UX

## Contract

`abird-host-manager` has one presentation protocol across commands, without
forcing every operation into the move transaction state machine. Every public
command leaf declares one output contract:

- `Structured`: one typed result with a semantic human view or one unchanged
  JSON document;
- `Stream`: an undecorated bounded or followed stream, including journal text
  and JSONL; or
- `Passthrough`: a byte-transparent interactive SSH or remote-command stream.

Global `--json` applies only to structured commands. Logs use their own
`--output json` JSONL contract. SSH and exec do not buffer or envelope the
remote byte stream.

## Human views

Structured commands select an explicit inspection, collection, action, fleet,
workflow, backup, or job view. Internal JSON serialization fields do not select
the view. In particular, backup records cannot be mistaken for transactions
merely because both contain `spec` and `phase` fields.

The visual vocabulary is semantic:

- read-only inspection reports facts without a success glyph;
- `✓` means terminal success or an already-satisfied postcondition;
- `●` means accepted, running, or otherwise nonterminal work;
- `○` is a neutral, nonterminal row: `○ pending` before a task starts,
  `○ <stage> done` after one finishes, and `○ <stage> done, finalizing` while a
  detached activation or rollback settles;
- `◇` means work deliberately deferred to deployment or a dry-run check that was
  not executed;
- `⊘` means interrupted or cancelled work: a distinct terminal outcome, not a
  host failure, whose row keeps its bounded output tail; and
- `✗` means failure; and
- dry runs say that no changes will be made and never claim success.

Completion phrases are lowercase and consistent: running rows use the stage noun
(`build plan`, `build`, `snapshot`, `closure relay push`, `prefetch podman`,
`health check`) and completion rows append `done`. Every phase's terminal
success summary uses the same wording, such as `✓ build done`,
`✓ snapshot done`, `✓ acquire done`, `✓ deploy done`, and `✓ health done`.
Casing is scoped to the labels that collapse into a phase: phase titles and
isolated message sentences keep their natural casing, while task, step, and
skipped rows stay lowercase.

Durable agent submission is not completion. Job views derive their state from
the retained job record. Fleet output retains one row per host and one overall
failure result, including partial success. Reboot reports submission rather than
claiming that a host completed its reboot.

Inspection and dry-run paths open both workflow and backup state read-only. A
missing state root remains missing; `list` reports an empty collection instead
of creating manager state.

## Interactive color

Color reinforces the existing glyph and prose vocabulary; it never replaces it.
Interactive terminals use one restrained semantic palette: success is green,
failure is red with readable red diagnostics, warnings and deferred work are
yellow, active work is cyan, headings alone are bold, rolling progress details
are dimmed, neutral outcomes and completed-line metadata use nixbot gray, and
structured field labels are blue. Completed phase rows color only the primary
phase outcome; host summaries color each typed status segment independently.
Successful skipped host rows are wholly dimmed while retaining their host
identity hue; warning/failure skip-like states remain semantically colored. Host
names are the one non-semantic use of color: each takes a stable identity color
from the shared nine-color nixbot host palette, hashed with FNV-1a, so parallel
rows stay distinguishable while the glyph and status word remain authoritative
for state. The same palette applies across all structured command families,
transient and durable progress, terminal failure rendering, deprecation
warnings, and the closeout confirmation prompt.

Input feedback is transient, not an outcome: pressed footer keys and changed
concurrency numbers briefly use pink-red (xterm 204). Feedback expires after
800ms through the existing input reader; no per-key timer/thread or extra log
message. Footer layout measures plain labels before applying color, favors the
pressed hint when space is tight, and always retains the cancellation hint.

The live footer's `ctrl/alt-e` shortcut is red `view errors` if the hidden
retained digest contains an error, or amber `view warnings` if it contains only
warnings. Explicit `warning:` lines stay amber even when they mention a failure.
`v` opens Errors if the digest contains an error, Run if not; `ctrl/alt-r`
always opens the live stream. The shortcut does not change the failure summary
or the on-disk diagnostics.

Color is automatic only when the destination stream is a terminal. Stdout and
stderr are detected independently, `NO_COLOR` and `TERM=dumb` disable ANSI, and
redirected output remains byte-for-byte plain. JSON documents, JSONL logs,
followed text, SSH, and exec passthrough never enter the colorizer. This keeps
machine and byte-transparent contracts stable while making interactive state
easy to scan.

## Progress ownership

Move commands retain durable journal-backed command steps. Ordinary repository,
service, unit, resource, wipe, backup, job-retry, and instance operations use
transient timed steps around their exact execution boundaries; they do not
acquire transaction authority merely to share the renderer.

Progress is nested. A child host-agent, transfer, or verification step may
temporarily become the active TTY line, but completing it restores the parent
span and its original timer. Redirected output remains append-only and contains
no terminal control sequences. JSON suppresses all human progress.

An interactive active step is a live lease on operator attention. It appears
before the blocking operation begins and redraws its elapsed time once per
second even when Git, Nix evaluation, SSH, or agent polling has not produced a
new event. Polling heartbeats and transfer byte/entry progress enrich that same
line; they are not responsible for keeping it alive. Repository publication
emits start/completion events at its real validation, commit, local-retention or
push, and verification boundaries, so the durable command journal and terminal
cannot claim a later step only after opaque work has already finished.

Lifecycle success language describes the postcondition, not the command verb:

- `move` initializes a migration, holds the target, and verifies the warm seed;
  it never says that the service or traffic moved;
- `prepare` reports a verified checkpoint;
- `run` alone reports that traffic moved to the target; and
- `close` reports a closed migration, with the state summary naming the
  canonical endpoint.

The workflow summary labels source-to-target intent as `Move`, never `Route`.
`State` is the only traffic/authority statement. Generated `Next` commands
preserve `--local` whenever repository evidence or retained command steps show
local authority, preventing an operator from crossing journal/publication
authority modes between lifecycle commands.

Host selection lists render the selected parent relation as a compact tree.
Every root remains a normal `- host` list item; descendants alone use tree
branches. Parentage is structural rather than repeated as metadata; host
identity keeps the stable Nixbot color while tree guides and endpoint/routing
metadata are muted. A node shows only a target that differs from its inventory
name plus `via <jump-host>` when proxied; a custom proxy command is
`via proxy-command`. Parent relationships alone do not imply a proxy, and proxy
arguments are never displayed. Route selection and transport targets are
unchanged.

Fleet deployment phases keep the selected-host roster visible. In the verbose
dashboard an oversized roster windows to its last hosts with a muted
`▲ N hosts above` marker, so the bottom of the roster stays on screen; the plain
dashboard still appends the full roster through the append-only snapshot path.
Each running host owns a bounded rolling tail of up to five safe semantic lines;
successful work collapses, while failed work retains its tail. Exact source
identity is printed once as startup metadata before build strategy. The phase
header keeps the primary phase/title on one line and renders only phase-local
occupancy, wave, outcome and elapsed metadata as muted, semantically wrapped
continuation lines. The final summary uses the same grammar with elapsed
metadata only. Build strategy shows the requested selector first and resolved
backend in muted parentheses (`auto (nix)`). The scheduler owns occupancy; a
finished substep is not a finished host-stage. Completed stage counts/times stay
in the live region, and each host's terminal outcome is published without
waiting for its siblings.

Host rows use a compact stage/outcome vocabulary for ordinary states
(`build done`, `snapshot skip`, `acquire skip`, `deploy blocked`,
`health skip`). Benign skips are muted; blocked, deferred and unavailable
nonfatal states use warning emphasis while retaining skipped phase accounting;
dynamic failures retain their diagnostic detail. Rows retain accumulated stage
work time across steps, including retries and finalization but excluding
admission queue gaps. Nested intervals count once. Current-step duration appears
additionally when distinct. Final `Hosts:` rows combine typed outcomes with
compact stage timings; adjacent skipped/not-run stages are grouped, with no
separate timing table. Long final rows wrap without truncation. Live `elapsed`
names stage wall time; total run time appears once in the final summary heading,
not a second live `Run` row. Exact source identity is invocation metadata
emitted once before build strategy after source authority is resolved; it is
never repeated in phase headers or the final summary. There is no timing toggle;
outcomes and timing remain independent of log verbosity.

Fleet parsing and help share one canonical Clap command schema with grouped
command/option sections and terminal-aware styling. Normal Clap help respects
the actual TTY width (`max_term_width(0)`), avoiding the long-help blank-line
layout and the 100-column cap that unnecessarily pushes whole option groups onto
second lines; narrow terminals still wrap normally. Environment-derived options
remain the default layer and explicit CLI matches overlay them. Legacy `nixbot`
code only translates compatibility action spellings/argv into this canonical
parser; it does not maintain a second option parser. The outer `fleet` wrapper
delegates bare/help/-h/--help directly before environment/Nix setup.

A running step with heartbeat stays plain `●` while producing output and pulses
`●`/`○` after a few quiet seconds. Twice the declared heartbeat interval without
a beat produces warning `no heartbeat · <age>`. Detached activation/rollback
retain their finalizing state until settlement. Step labels keep transport
builders and readiness parents as detail, without repeating the host column.

`+`/`=` and `-` adjust one invocation-wide target for subsequent work, including
later stages; decreases drain rather than cancel. Before the first adjustment,
per-domain/stage startup limits apply. Afterwards only the manual global target
and hard constraints (including an optional per-domain maximum) govern slots. No
domain bonus counter or renderer-side admission decisions. Source identity comes
from execution inputs, not the manager binary or a later caller HEAD. See
[preparation and progress](host-manager-preparation-and-progress-2026-11.md) for
these boundaries. Output ownership is consistent by phase:

- build shows normalized Nix evaluation, realization, copy, and store events;
- snapshot shows parent-readiness lifecycle events and the captured generation;
- acquisition shows normalized closure transfer, admission, Podman prefetch, and
  AI-model prefetch events;
- deployment shows pre-switch events and follows the detached activation or
  rollback log while its target-local unit is alive; and
- health hides the collector wire format and publishes parsed per-attempt
  healthy, settling, or failure facts from Rust.

Every step's process output is governed by one presentation policy. Curated
operational output and activation lifecycle output pass through terminal
sanitization, contextual secret redaction, and bounded phase-specific
allowlists. Redaction hides a line only when it carries a structural secret
marker (`-----BEGIN`, `Authorization:`, `Bearer`, cookie headers, or a
credential URL whose authority holds `user:password@`) or a secret-shaped field
name (`token`, `secret`, `password`, `api_key`, and similar) followed by a
separator and a value. Credential detection is scoped to each URL's authority,
and benign store paths and filenames that merely embed such words, such as
`<hash>-api-token.key.age`, `libsecret`, or `etc-ipsec.secrets`, stay readable
in the full verbose stream. This keeps relay-push lines that print both a cache
URL and an `ssh-ng://user@host` store readable instead of redacting every path.
Machine protocols, activation result frames, identity-upload contents, and
control commands never reach human progress or retained human failure tails.
Identity uploads and installs appear only as their own step rows; their raw
streams remain available only in private diagnostic files. `--verbose`
independently shows sanitized and contextually redacted non-protocol subprocess
output; dashboard admission never controls whether verbose output is emitted.

Severity matching skips canonical `/nix/store/<hash>-<name>` object names, not
the lines that mention them: copying `libgpg-error` is neutral, but a failed
copy is red. The path remains visible in the log.

Verbose lines use the muted nixbot gray so they recede behind phase progress,
with error lines in red and warning lines in the milder amber nixbot uses
(256-color 178); red wins when a line carries both signals. On an interactive
terminal the verbose stream is a bounded live tail rendered through the same
clear/redraw path as the dashboard, with one blank row between the tail and the
dashboard, and it is throttled on high-volume streams. The whole region (logs,
separator, dashboard, a blank row, and the footer) is rendered inline at the
cursor and sized to its content, so it takes only the space it needs and the
terminal scrolls naturally as it grows. A terminal resize reflows the screen, so
the tracked row count no longer locates the region and an old frame the terminal
pulls back into view can wedge it; the next frame that draws the region
therefore wipes the visible screen and homes the cursor before repainting. That
discards visible lines that have not yet scrolled off, committed output
included, while older scrollback survives. A size the terminal cannot report (a
pty reading zero mid-resize) keeps the last known size for layout, but counts as
a possible reflow whenever a region is already painted: the reflow may have
happened at a width we cannot see, so a wrapped line would understate the rows
and the next frame wipes rather than trust the count. The first readable size
after an unknown first paint wipes the same way, and a frame that replaces an
append-only snapshot wipes so an oversized roster cannot strand stale frames
behind a shorter one. A terminal that never reports a size at all (a pty whose
window size is never set) has no width to wrap or count against and no size
change to detect, so its live region keeps the fixed default budget and can
wrap; that is the one case the reset cannot correct. A `● Logs` header opens the
block whenever verbose is active, naming the active view (`run` or `errors`) and
when the oldest line that view still holds was recorded
(`● Logs · run · since 14:32:05`), so it is the verbose indicator; the footer
adds the view keys only while the section is open
(`keys: v: verbose · ctrl/alt-r: run · ctrl/alt-e: errors · ctrl-c: …`). Hiding
with `v` drops the live ring so the next redraw shrinks the region back to just
the dashboard; redirecting output still appends plain lines. The section has two
views: `ctrl-r` shows the live stream (a bounded ring,
`VERBOSE_MAX_LIVE_LINES`), and `ctrl-e` shows every error and warning retained
for the run (`VERBOSE_MAX_RETAINED_LINES`) with up to `VERBOSE_CONTEXT_LINES`
lines of ordinary output on each side. Consecutive retained lines stay together,
while runs separated by elided output are joined by a `...` line, so a line
shared by two overlapping windows is never duplicated. Errors and warnings are
recorded even while the section is hidden, so `ctrl-e` after a hide still shows
what went wrong; non-interactive runs record and print nothing extra. Both views
date the oldest line of the buffer they render, so the label restarts with the
live ring after a hide, moves forward as the ring or the digest evicts older
lines, and never claims to reach further back than the content on screen. Every
producer feeds the section through one emitter, so an agent-driven deploy
(`--nixbot-deploy`) shows the same views and keys as a native fleet run rather
than a second, parallel stream, and the section still renders while a wait owns
no dashboard. Every shortcut also has an `alt` form (`alt-r`, `alt-e`,
`alt-h/j/k/l`), because a terminal that consumes the control bytes would take
the key with it, and the footer drops whole groups of hints on a narrow terminal
(the view pair leaves together) so the escalating `ctrl-c` label is never cut.
When the active view is taller than the window, `ctrl-k`/`ctrl-j` scroll by
lines and `ctrl-h`/`ctrl-l` by half-viewport pages, `esc`/`ctrl-g`/`alt-g`
return to the newest content (a bare `esc` resolves after the alt-key window),
and the separator row below the logs becomes a muted
`▲ N above · ▼ M below · ctrl/alt-h/j/k/l: scroll · esc/ctrl/alt-g: newest`
marker instead of crowding the footer. A terminal resize re-fits the window and
returns it to the newest content rather than leaving it scrolled against the old
height. Four details keep the toggle honest: the dashboard and verbose state
live in the shared progress state so the key reader's reporter clone redraws the
same region, the heartbeat renders through the same builder so it can never
clear a different region, the footer only shows when a key reader owns stdin,
and every writer holds the output lock across its region redraw so two writers
cannot each append a region while `rendered_lines` tracks only one. Each logical
update buffers its terminal changes under that lock, then flushes once.
Interactive frames use DEC synchronized-output markers so supporting terminals
wait for the complete frame even when its bytes arrive in separate chunks.
Ordinary updates retain the last painted rows and overwrite only changed rows,
erasing stale suffixes after their replacements. Identical frames emit nothing;
shrinking clears obsolete rows, and growth reserves only the added rows. Full
clears remain for permanent output, resize recovery, and snapshot replacement,
not every streamed line. This avoids blanking the dashboard even when a terminal
ignores synchronized-output markers. Redirected output remains immediate, plain,
and unframed; panicking frame construction publishes nothing.

Live frames hide the text cursor: vertical row rewrites preserve the last edited
column, which otherwise leaves a moving block beside the footer. Permanent
messages keep it hidden while a live region remains; completion or region
release makes it visible again. Only actual terminal writes publish cursor
ownership. Normal return, failure, panic (including a held output lock), and
forced interruption restore visibility through shared terminal cleanup, even
without a key reader. Emergency cleanup closes a possibly interrupted
synchronized frame before showing the cursor, using atomics and `write(2)`
without reporter/stdio locks. Real-PTY tests cover these exit paths and raw-mode
restoration. Redirected output and empty refreshes emit no cursor controls.

CLI startup claims stderr when it installs terminal cleanup. Library calls emit
plain diagnostics instead, so unit and binary tests retain libtest capture even
on a TTY. Use a local reporter for state assertions and a private PTY for
terminal behavior. An interactive heartbeat borrows shared reporter state for
each tick; it cannot keep an abandoned span alive by owning the reporter.

Host tails, phase tails, and verbose output share one 50 ms redraw budget. All
input still updates bounded state and failure evidence; only painting is
coalesced. Lifecycle changes and operator input repaint immediately. The
existing heartbeat flushes the newest state when a burst goes quiet.

The October 29 build-only flicker follow-up verified that the running Nix
package already contained the batched-frame fix. That fix was insufficient:
semantic build lines bypassed the verbose-only throttle, and 1,000 lines still
caused 1,000 full clear/repaint writes (677,476 bytes in the twelve-host
regression). Routing/reconciliation had not changed those producer paths. Shared
throttling and changed-row rewriting remove the demonstrated repaint storm; the
precise reason it became perceptible in later runs was not established.
Regression coverage includes burst retention, unchanged rows, immediate
lifecycle flushes, and 392 modeled transitions covering growth, shrinkage, and
bottom scrolling.

Every region line is truncated ANSI-aware to the terminal width so it stays on a
single row, because `rendered_lines` counts rows and a wrapped line would leave
its extra rows uncleared on hide. Nothing is printed after the run summary.
Native fleet runs capture the `v` key on an interactive terminal, streaming the
tail at runtime without restarting the command. Verbose attribution drops the
duplicate host when a step already names its executor (`build via pvl-x2`, not
`build via pvl-x2 pvl-x2`). The reporter owns the single open/closed state, so
the key reader and `--verbose`/`--build-logs` drive one source of truth that
nested in-process workers share. The command seeds it once, at startup
(`FleetProgress::begin_command`), because a run builds a view per phase and per
host: a constructor that also reset the section closed it and wiped its history
on every host. One reader owns the terminal while any producer holds it and
releases it on the last drop, so a multi-job agent run keeps one reader across
every job. The reader keeps `ISIG` intact so Ctrl-C still interrupts, restores
the original terminal attributes when the last owner drops, and is not installed
when stdin is not a terminal, when a repository-script re-exec will own the
process, when the run reads a staged patch from stdin, or when JSON output
suppresses human progress. Ctrl-C is a two-step confirm: a first press only arms
the cancel and expires after the confirmation window with no cancel; the second
press cancels gracefully, waiting for an in-flight activation; the third forces
an immediate `_exit`. The footer's `ctrl-c` label tracks that escalation
(`cancel`, then `confirm cancel`, then `force exit`), and once the cancel is
confirmed a `Cancel interrupt received · cancelling` line appears just above the
footer so the unwind reads as deliberate. On an interactive terminal the handler
does not write to stderr, so the state is rendered through the normal live
region instead of corrupting it. Unknown default-mode output fails closed to a
generic diagnostic pointer instead of relying on error keywords. SSH key
discovery and local closure copies are attributed to the affected host instead
of appearing as unrelated phase-level chatter. Nix store events must contain one
validated store-root basename, and manually published SSH or health-operation
lines pass a separate semantic allowlist. Health details expose only validated
user and systemd-unit identifiers or a generic diagnostics pointer; decoded
collector text is never copied directly into the default host tail.

The activation log follower is observational rather than authoritative. If it
exits early, the observer continues bounded result polling and drains only new
complete log lines by ordinal; the target-side result frame alone determines
activation success or failure.

## Stability and tests

Public JSON values remain unchanged by presentation. A structured failure emits
exactly one JSON document, including fleet partial failure and controller
forwarding paths. Pure renderer tests cover workflow, backup, job, fleet,
inspection, dry-run, and nested-progress behavior. Parser tests assign an
explicit contract to every public command family and reject global `--json` on
streams and passthroughs.

Use the supported shell for the authoritative Rust gate:

```console
nix develop .#abird-host-manager --command \
  cargo test -p abird-host-manager -- --test-threads=1
```
