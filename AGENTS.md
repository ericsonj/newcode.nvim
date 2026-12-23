# Agent guide

newcode.nvim is a Neovim plugin in Lua: read AI-written code as a story, so the developer understands it before approving it. The idea is in [Brainstorm.md](Brainstorm.md), the file format in [StoryFormat.md](StoryFormat.md).

## Tests

Run from the project folder after each change:

```sh
nvim --clean --headless -l tests/run.lua         # all groups, at the same time
nvim --clean --headless -l tests/run.lua turn    # one group
```

- There is one test file, `tests/run.lua`. It prints TAP, with one line for each test.
- A group is the word before `:` in the name of a test.
- Tests never call the real Claude and never write in the real state folder of Neovim.

## Code

| File | Role |
|---|---|
| `view.lua` | The session: windows, keys, navigation. The only file that knows the screen. |
| `panel.lua`, `graph.lua`, `progress.lua` | Build text. They change nothing. |
| `story.lua`, `check.lua`, `anchor.lua`, `spaces.lua` | Read the story and compare it with git, without AI. |
| `links.lua`, `changes.lua` | Where a name in a text goes, and the changes of one file. They change nothing. |
| `runner.lua`, `junit.lua`, `process.lua` | Run the checks and read the results. |
| `agent.lua`, `talk.lua`, `swap.lua` | Everything that uses Claude. It can only read. |
| `project.lua`, `setup.lua` | Settings of a project, and the approval of its commands. |
| `rating.lua`, `level.lua`, `cards.lua`, `game.lua`, `profile.lua` | The learning loop: rating, levels and cards. Only `profile.lua` writes, in the private profile. |

- An AI writes `story.json` and `.newcode/config.json`. Never trust their content: check the shape, the paths, and never run a command that the developer did not allow.
- Comments say why, not what. Texts for the developer use short sentences and common words.
- Keep the plugin general: nothing about one company or one project.

## Skills

| Skill | Description | File |
|---|---|---|
| `newcode-story` | Writes the story of a code change and checks it | [SKILL.md](skills/newcode-story/SKILL.md) |
