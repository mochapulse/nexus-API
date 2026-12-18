<!-- BEGIN drbe-template -->
## Optional skills

You may use these skills when relevant. Existing repository instructions still apply.

- **[drbe-ODD-methodology](.agents/skills/drbe-ODD-methodology/SKILL.md)** — plan,
  implement, and verify a change, or resume an existing ODD plan.
- **[drbe-git-flow](.agents/skills/drbe-git-flow/SKILL.md)** — prepare branches,
  commits, pushes, and pull requests against `main`, and manage `VERSION`, tags, and releases.
- **[drbe-stack](.agents/skills/drbe-stack/SKILL.md)** — preferred layout, entry points,
  tools, stack, logger, and deployment for new projects.
- **[drbe-agents-orchestrator](.agents/skills/drbe-agents-orchestrator/SKILL.md)** — turn
  an idea into an implemented change with subagents: parallel exploration, ODD plan, one
  workstation per branch in `/tmp`, implementers and independent reviewers. The subagent roles are
  defined once in `.agents/roles/drbe-agents-*.md`.

## Language

Code and code comments are always English. Documentation is English unless the user explicitly asks
for Spanish. A user interface in Spanish is exempt; its code and comments stay English.
<!-- END drbe-template -->

## Language rules for this project

All code and files are in English: source, comments, documentation, commit messages, and any other
file. Talk to the user in Spanish only if the user writes in Spanish or asks for it. Never mix the
two languages in one reply (no Spanglish): each reply is entirely English or entirely Spanish.

## Legacy code reference

This repository is a from-scratch, improved rewrite of the legacy project at
`~/GIT/Mocha/nexus-API/`. Treat that directory as the read-only legacy reference: consult it to
understand existing behavior, endpoints, and data, but do not modify it and do not copy its code
as-is.

## Dependencies

Add as many dependencies as the work needs. When a maintained crate (or package) is the usual choice
for a job, use it instead of writing the code by hand: for example `clap` for arguments, an HTTP client
for requests, `serde` for data. There is no dependency budget. Keep the stack rules: dev tools only in
`[dev-dependencies]`, `Cargo.lock` committed, and CI (`clippy -D warnings`, tests) green.
