# FOD installer rules

**Każda zmiana musi rozwiązywać konkretny, potwierdzony problem istniejącej instalacji FOD.**

Prefer the smallest safe fix supported by evidence. Do not expand functionality or architecture without explicit user approval. Review the complete parent-to-commit diff after every commit.

- After completing work on a branch, run the required validation, review the committed diff, and merge the branch into `main`. Verify the resulting `main` state. Do not merge while validation failures or unresolved blockers remain.
