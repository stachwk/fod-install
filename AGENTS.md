# FOD installer rules

**Każda zmiana musi rozwiązywać konkretny, potwierdzony problem istniejącej instalacji FOD.**

Prefer the smallest safe fix supported by evidence. Do not expand functionality or architecture without explicit user approval. Review the complete parent-to-commit diff after every commit.

- After completing work on a branch, run the required validation, review the committed diff, and merge the branch into `main`. Verify the resulting `main` state. Do not merge while validation failures or unresolved blockers remain.

## Distributed deployment assumption

FOD is designed primarily for distributed, multi-host deployments. Never assume
that PostgreSQL, FOD clients, installers, exporters and Prometheus run on the
same machine. Single-host deployments are a supported special case, not an
architectural prerequisite. Use explicitly configured network endpoints and
credentials; do not assume localhost, a shared Docker network, local container
access or shared filesystem paths across hosts. Validate remote connectivity
and component independence where relevant. PostgreSQL remains the logical
authority for shared filesystem correctness. Do not introduce new functionality
solely to enforce this rule; apply it to the task at hand.

## Explicit privilege boundary

Do not embed `sudo` or other automatic privilege escalation in scripts.
The operator grants required privileges at invocation (for example,
`sudo ./fod.install`). Check required privileges before side effects and fail
with a clear diagnostic if they are missing. Keep user-session and FUSE tests
in the intended user's context. Remote authorization is independent of local
privileges; never assume local root implies remote root. Prepare privileged
test prerequisites externally (including sleep inhibitors), and verify them
before testing. Do not weaken authorization policies to make tests pass.

## Verification workflow

Inspect repositories directly using available repository tools. Coordinate multi-host tests from one controller over SSH, with
explicit endpoints and isolated test resources. Do not use `set -e` in
commands intended for interactive terminal pasting. Validate long scripts
before execution. Report actual results, blockers and untested scenarios.

## Living dependency graph

Maintain a versioned dependency graph appropriate to this repository. Before changing code, inspect affected callers, callees, shared state, external interfaces, transactions and lock ordering where applicable. Update affected nodes, edges and validation evidence in the same change; record the source revision and distinguish VERIFIED_CODE, VERIFIED_TEST, UNVERIFIED, FAILED and STALE. Review the complete parent-to-commit diff and graph impact after committing. Keep cross-repository interfaces explicit. Use docs/architecture/function-graph/ or an existing equivalent; initialize unknown areas as unverified, never invent edges. Respect existing versioning, validation, privacy and publication rules; public repositories must not expose private implementation details. The graph does not replace tests. If local evidence or graph synchronization is unavailable, report it explicitly.

## GitHub-first implementation

Implement code, documentation and dependency-graph changes, create commits and publish them directly in GitHub using available repository tools. Reserve laptops for synchronization, builds and validation. Prepare a Codex goal only when explicitly requested by the user. If direct repository writes are unavailable, report the blocker instead of delegating implementation to a laptop. Preserve existing branch, versioning and verification policies. Review the complete parent-to-commit diff after every commit.
