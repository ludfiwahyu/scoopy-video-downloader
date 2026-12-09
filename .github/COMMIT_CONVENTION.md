# Commit convention

Format: `<type>(<scope>)<!>: <subject>`

- Subject: imperative mood, lowercase start, no trailing period, header max 72 chars.
- Scope is optional: `core`, `ui`, `safari`, `chrome`, `queue`, `hls`, `ci`, etc.
- `!` after type/scope marks a breaking change; explain it in the body as `BREAKING CHANGE: ...`.
- Body (optional): why, not what. Wrap at 72 chars.
- No `Co-authored-by`, `Signed-off-by` or any Claude/bot attribution.

| Type | Use for |
|------|---------|
| feat | new user-facing feature |
| fix | bug fix |
| docs | documentation only |
| style | formatting, whitespace, no logic change |
| refactor | code change that neither fixes a bug nor adds a feature |
| perf | performance improvement |
| test | add or fix tests |
| build | Xcode project, SwiftPM, dependencies |
| ci | GitHub Actions, hooks |
| chore | maintenance that fits nothing above |
| revert | revert a previous commit |

Examples:

```
feat(queue): add pause and resume for chunked downloads
fix(hls): handle AES-128 key rotation between segments
refactor(core)!: rename DownloadTask to DownloadJob
ci: delete assets of old releases after publish
```

Enforced by `.githooks/commit-msg` locally and the `guard` job in `.github/workflows/release.yml`.
