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
