# Codex

Codex runs in the project's container on the Codex account used least (`--account <name>` for another); it uses no Claude quota. Read-only questions run in a throwaway container instead. It has no web search: web research is a Claude task.

| Need | Use |
|---|---|
| Folder-structure report before a task, a second look at one bug or file | `proj ask <name> codex [--repo <folder>] - <<'EOF'` (read-only) |
| Look through a folder that is no project | `proj ask codex --dir <folder> - <<'EOF'` (read-only): folders in the workspace root, or in `ASK_DIRS`, which only the user sets |
| Image for review, new or edited | `proj ask <name> codex --image <file.png> [--ref <path in project>] "<description>"`, then publish it. To add it to the repo, a task copies `/var/agent-hub/tasks/asks/<id>/<file>` and commits |
| Image straight into the repo, or one scoped change inside a Claude task | tell the project agent to run `ask-codex --image <path>` / `ask-codex --write "<change, files, verify command>"`, check the result and commit |
| A small change with no Claude at all | `proj task <name> --codex`: commits, but no push, PR, merge or harness skills. For a PR, follow up with a Claude task `--from` it |

- Model and effort: `--model <gpt-…>` and `--effort <low|medium|high|…>` on `proj task --codex`, `proj ask`, and `proj reply` to a Codex task; a project's default: `proj model <name> --codex <model> --effort <level>`. Use them when the user names one; `proj status <task>` shows what ran.
- In a project with Relay on, Codex reads Relay itself (`relay` command and MCP server, manuals included): name the document or manual to read. On an account with a Relay key of its own (only the user sets it: `proj helper relay`), a `--codex` task also records its work there: name the work item.
- Ask one narrow question with the folders to read and the shape of the answer ("≤ 15 bullets, file paths, no code"); answers are cut at 12 KB. Never use it to review whole diffs.
- Its answers are input, not facts: verify what a decision depends on.
- No account or not logged in: give the user the `proj helper login` command from the message. At its limit: use a Claude task.
