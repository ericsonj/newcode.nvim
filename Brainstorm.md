# newcode.nvim

A LazyVim plugin that helps you understand AI-written code before you approve it.

## Why

AI now writes the code. The developer's job is to understand it and decide. This plugin leads you through each change by the hand.

## Principles

1. **Global view first.** A change can be huge. You must understand the whole idea and the main steps. Details are optional.
2. **Tell a story.** Every hunk has a place in the story, in story order, not file order. Main hunks get a full explanation. Small ones share one line.
3. **Teach, not only deliver.** A change is done when the developer understands it and the concepts behind it.
4. **You write the key parts.** The AI leaves the critical code for you. The maximum number of lines and words is configurable.
5. **Keyboard only.** Follow the LazyVim way.

## Flow

1. **Plan:** request a change in the repository.
2. **Start session:** the AI agent writes the code and a summary of the changes (JSON).
3. **Review in Neovim:** start with the global view, follow the main steps, write the key parts, answer and ask questions.
4. **Loop:** the AI reviews your answers, questions and code, then updates the change. Repeat step 3.
5. **End session:** answer one final question, then approve the change. You can approve early, and the record lists what you skipped.

![Flow](image.png)

## Epics

- **Story file:** the JSON that the agent writes and the plugin reads. See [StoryFormat.md](StoryFormat.md).
- **Global view:** the whole change in a few sentences, its chapters, a map and the main decisions.
- **Story view:** walk through a chapter, one step at a time.
- **Your turn:** write the critical code yourself. A step is understood only when its checks pass. You can skip it, and the record says what failed. Help grows only when you ask: blank body, hints, gaps, then the AI writes it.
- **Questions:** you ask the AI, and the AI asks you.
- **Map:** a graph of the change. It opens by itself for big changes, by default more than 10 files.
- **Session:** start, loop, approve, and keep the record.
- **Any project:** the checks work with any tool that writes JUnit XML, TAP or TeamCity. If the plugin does not know a project, it gives you a prompt, and an AI agent writes the settings. You see the commands and allow them once.

## UI

Mockups: https://claude.ai/artifact/FFzPhUtwsLUfM1fnXkUUtW

- **Default:** story on the left, real file on the right.
- **Toggle:** a map of the change, with the selected step below.
- **Questions:** asked in the story panel, so the code stays visible. Claude Code answers, read only. Without it, you compare your answer yourself.

## What is always a main step

The AI decides what is a main step and what is a detail. These are always main steps, and the AI cannot hide them as details:

- Code that deletes or changes stored data.
- Code that touches login, permissions or secrets.
- Code that changes a public API.

The plugin also checks path patterns from the config, without AI. Code in those paths is never a detail.

## Final question

One question about the global view, answered in your own words. Example: "What happens now when a customer pays?"

- The AI compares your answer with the story and shows the ideas you missed.
- It never blocks you. You can read the step again, change your answer, or add a note if the AI is wrong.
- Your answer and the result go in the record.

## The record is private

The record keeps your answers, failed runs and skipped steps. It is private by default, so you can answer honestly.

- The plugin keeps the `.newcode/` folder out of git with `.git/info/exclude`. No file of the team changes.
- You can set `record = "git"` to share it with the team.
- The AI agent reads the record, because it needs your answers for the next round.

## Config and who picks the critical code

By default the AI picks the critical code and tells you why. You can change this in the config:

```lua
opts = {
  big_change_files = 10,         -- open the map above this number
  always_main = { "migrations/**", "src/auth/**" },
  tests = {                      -- how to run the checks. Vitest, PHPUnit and Node need nothing
    { files = "**/*.php", needs = "vendor/bin/phpunit", cmd = { "vendor/bin/phpunit", "--teamcity", "{file}" }, format = "teamcity" },
  },
  record = "private",            -- "private" or "git"
  your_turn = {
    decide = "ai",               -- "ai", "rules" or "me"
    max_lines = 8,               -- most lines you write in one turn
    max_words = 60,              -- most words you write in one turn
    always = { "src/auth/**" },  -- always give me a turn here
    never = { "**/*.test.ts" },  -- never give me a turn here
  },
}
```

- **ai:** the AI picks. No question at session start.
- **rules:** you get a turn only in the `always` paths.
- **me:** the AI proposes, and you accept or swap at session start.

Limits and paths apply in every mode. If a change is longer than the limit, the AI writes the rest. Names and numbers are a draft.

**Swap:** put the cursor on other code and press `<leader>vx`. That part becomes yours, and the AI writes the old one. The code is already there, so it is the solution. The AI only prepares the goal and the hints, while you read on.

## The learning loop

A closed card, a short exercise at your level, and the card opens. One card of each story is gold, and nobody says which. Some days later, an old card comes back with a question of 10 seconds.

Limits, so it stays healthy:

- The reward is always knowledge, never only points.
- The story has an end. The last page never says "do one more".
- No luck, no daily streak, no timer, no message outside a story.
- At most one old card for each story, and ignoring it costs nothing.
- `game = false` turns everything off.

**No ranking.** You play against the exercises, never against other people. A ranking rewards speed and hiding mistakes, and this plugin wants the opposite: slow reading and honest answers. The profile never leaves your computer.

## Open decisions

- None for now. The next ones come from using it on real changes.
