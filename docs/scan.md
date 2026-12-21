# Code scanning

Private repositories have no GitHub Code Security (it is billed per committer), so they scan in CI with free tools:

- **Semgrep CE** reads the code with the `p/default` rule sets.
- **osv-scanner** checks every lockfile against the OSV advisory database.

Public repositories use CodeQL default setup, which is free there. Secret Protection (secret scanning and push protection) stays on everywhere.

## Using it

Add `.github/workflows/scan.yml` to a private repository:

```yaml
name: scan

on:
  pull_request:
  schedule:
    - cron: "17 5 * * 1"

permissions:
  contents: read

concurrency:
  group: scan-${{ github.ref }}
  cancel-in-progress: true

jobs:
  scan:
    uses: cuesoftinc/.github/.github/workflows/scan.yml@v1
```

On a pull request each job fails only on findings the pull request adds; the weekly run reports everything and passes. The checks are `scan · semgrep` and `scan · osv`.
