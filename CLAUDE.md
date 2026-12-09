# Repo rules

- Commit and push only to `dev`. Never commit on `main`, never push `main` directly.
- `main` changes only through a pull request from `dev`. No other source branch.
- Release is automatic when a PR is merged into `main`: macOS build, new GitHub Release, assets of older releases deleted.
- Never add `Co-authored-by`, `Signed-off-by`, "Generated with Claude Code" or any trailer/byline that makes Claude, Anthropic or a bot appear as contributor.
- Commits are authored only by the repository owner (local git identity).
- Do not commit from CI. CI only builds and publishes releases.
- Commit messages follow Conventional Commits: see `.github/COMMIT_CONVENTION.md`. Hook rejects non-conforming subjects.
- Hooks live in `.githooks/`. Enable after clone: `git config core.hooksPath .githooks`.
