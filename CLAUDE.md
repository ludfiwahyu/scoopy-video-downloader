# Repo rules

- Commit and push only to `dev`. Never create commits on `main`; never push `main`.
- Never add `Co-authored-by`, `Signed-off-by`, "Generated with Claude Code" or any trailer/byline that makes Claude, Anthropic or a bot appear as contributor.
- Commits are authored only by the repository owner (local git identity).
- Do not commit from CI. CI only builds and publishes releases.
- Hooks live in `.githooks/`. Enable after clone: `git config core.hooksPath .githooks`.
- Commit messages follow Conventional Commits: see `.github/COMMIT_CONVENTION.md`. Hook rejects non-conforming subjects.
