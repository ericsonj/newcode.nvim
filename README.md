# newcode.nvim

Read AI-written code as a story, so you understand it before you approve it.

The idea is in [Brainstorm.md](Brainstorm.md). The file format is in [StoryFormat.md](StoryFormat.md).

## Status

Works today:

- Story on the left, the real file on the right.
- Each story asks first: learn with exercises, or read it fast.
- Starts with the global view, then one step at a time.
- Links from the story to the code: the places of a step, and the names in its text. A bar above the code says which change you see, and the keys to the next one.
- Compares the story with `git diff`, without AI. Anything the story does not explain is listed.
- Lines where only spaces changed, for example after a formatter, are one short line for each file, not a problem.
- Your turn: you write the critical code, and its checks run when you save. A step with a failing check cannot be marked as understood, only skipped.
- The exercise says what the code is for, which values you have, and shows examples. At level 1 and 2 it also has the plan in plain words.
- Help for your turn grows only when you ask: hints, then gaps to fill, then the AI writes it.
- Questions: the AI asks you, and you ask the AI. A missing idea is only a hint where to read again, until you ask for the answer.
- The right answers: in a step after two tries, and for the whole story on a page before approve.
- The final question, and approve: with a record of what you skipped. It can stage the files, or send the change back to the AI.
- A card with extra knowledge opens when you solve an exercise. One card of each story is gold. Some days later it comes back with a short question.
- A rating that grows with the code you write and the questions you answer. A try always costs less than a skip.
- A Claude Code skill writes the story, and checks it.
- After your checks pass, compare your version with the AI version, and keep the one you prefer.
- Swap: choose other code to write, and the AI writes the old part.
- A map of the change. It opens by itself when more than 10 files change.
- Remembers what you understood, skipped and what failed, in a private `record.json`.
- Several stories in one project: the list shows the title, the status and the folder of each one, newest first.

Copilot is not paused during your turn. Do not accept its suggestion if you want to practice.

## Install (LazyVim)

Needs Neovim 0.11 or newer and git. Create `~/.config/nvim/lua/plugins/newcode.lua`:

```lua
return {
  "ericsonj/newcode.nvim",
  branch = "stable",
  main = "newcode",
  cmd = "Newcode",
  keys = {
    { "<leader>v", "", desc = "+review" },
    { "<leader>vv", "<cmd>Newcode<cr>", desc = "Open or close story" },
  },
  opts = {},
}
```

- `stable` only gets changes that were read and approved. `main` gets them first.
- `:Lazy update` gets the new version.
- To work on the plugin itself, clone it and write `dir = "~/path/to/newcode.nvim"` in place of the name and the branch.

## Try it

The demos are in the plugin folder. lazy.nvim puts it in `~/.local/share/nvim/lazy/newcode.nvim`:

```sh
plugin=~/.local/share/nvim/lazy/newcode.nvim
$plugin/scripts/demo.sh /tmp/newcode-demo
cd /tmp/newcode-demo && nvim src/auth/login.ts
```

Or the PHP example. Its checks need PHPUnit, so the script tells you how to install it with Composer or Docker:

```sh
$plugin/scripts/demo.sh /tmp/newcode-php php
```

Press `<leader>vv`.

## Write a story with Claude Code

Install the skill once. The link points into the plugin, so `:Lazy update` updates the skill too:

```sh
mkdir -p ~/.claude/skills
ln -s ~/.local/share/nvim/lazy/newcode.nvim/skills/newcode-story ~/.claude/skills/newcode-story
```

Then, in any git repository:

```
/newcode-story add a limit of 5 wrong passwords per minute
/newcode-story explain my changes that are not committed
```

Claude makes the change, writes `.newcode/<id>/story.json` and fixes it until two commands pass:

- `check`: the story explains every changed line.
- `prove`: the checks of your turn fail with the stub and pass with the AI solution.

Open it in Neovim with `<leader>vv`. The skill follows the options of your Neovim config, after the plugin ran once.

The skill tells Claude never to open files that look like secrets, like `.env` or keys, and to write `<secret>` in place of any password or token it sees. That is an instruction, not a lock. Keep secrets out of git, and deny them in your Claude Code permissions too.

## Keys

| Key | Action |
|---|---|
| `<leader>vv` | Open or close the story |
| `]n` / `[n` | Next / previous step |
| `]g` / `[g` | Next / previous change in the file on the right |
| `<leader>vd` | Mark the step as understood and go on |
| `<leader>vs` | Skip the step. The record says so. |
| `<leader>vu` | Open the step again |
| `<leader>vm` | Open or close the map |
| `<leader>vc` | Compare your version with the AI version |
| `<leader>vx` | Write this code yourself: the function under the cursor, or the selected lines |
| `<leader>va` | Ask the AI about this step |
| `<leader>vr` | Answer the question of the AI |
| `<leader>vh` | More help for your turn. The story says what the next help does. |
| `<cr>` in the story | Open a step, a place in the code, a problem or the output of a check. Choose an action. |
| `p` in the story | Show the code, but stay in the story |
| `za` in the story | Show or hide details |
| `h` `j` `k` `l` on the map | Move. The story and the code follow. |
| `<cr>` on the map | Open the code of the box |
| `q` | Close the story or the map |

Only `<leader>vv` always exists. The other keys exist while a story is open.

`:Newcode setup` and `:Newcode approve` are for the tests of a project, see [Checks](#checks).

`:Newcode check` compares the story with the change again and puts the problems in the quickfix list.

`:Newcode progress` shows your skills, your cards and this project, also without a story. See [Your progress](#your-progress).

## Options

```lua
opts = {
  width = 52,
  always_main = { "**/migrations/**", "**/auth/**" }, -- never a detail
  big_change_files = 10,                              -- open the map above this number
  record = "private",                                 -- or "git"
  your_turn = {
    decide = "ai", -- "ai", "rules" (only in `always` paths) or "me"
    max_lines = 8,
    max_words = 60,
    always = {},
    never = {},
  },
  offer_fast = true, -- ask "learn or fast" on the first page. false: always learn
  answer_after = 2, -- tries before a step can show its answer. 0: at any time. false: only at the end
  game = true, -- the rating. false: nothing about it is shown or saved
  agent = { cmd = "claude", model = "sonnet", timeout = 120000 }, -- false: no AI
  keys = {
    next = "]n",
    prev = "[n",
    next_change = "]g",
    prev_change = "[g",
    done = "<leader>vd",
    skip = "<leader>vs",
    undo = "<leader>vu",
    map = "<leader>vm",
    help = "<leader>vh",
    ask = "<leader>va",
    reply = "<leader>vr",
    compare = "<leader>vc",
    swap = "<leader>vx",
  },
}
```

## The AI inside Neovim

Three keys call Claude Code (`claude -p`): `<leader>va`, `<leader>vr` and `<leader>vx`. Each call uses your Claude account and takes some seconds.

- It can read and search the project. It cannot change files or run commands.
- It skips hooks, plugins and `CLAUDE.md`, and keeps your permission rules. `.env` files are always blocked.
- Your question, your answer, the text of the step and the diff of its files are sent to Claude.
- With `agent = false`, or when a call fails, you compare your answer with the ideas yourself.

## Learn or fast

Not every change is for learning. So the first page of a story asks how you want to read it:

- **Learn:** you write a part and answer the questions.
- **Fast:** the plugin puts the finished code in your file, and hides the exercises. Nothing counts for or against your rating, and the record says that you read it fast.

You can change your mind on the first page, or with `:Newcode fast` and `:Newcode learn`. Your own code is never lost: when its checks pass it stays in the file, and when it is not finished it comes back if you change to learn.

When you learn, help grows only when you ask. The AI version opens after **one try of your own**, right or wrong. Saving the empty function is not a try. You can always skip the step.

## Rating

Each exercise of a story has a score: the code you write, and each answer. Your rating moves with it, like the ELO of chess, with two differences:

- **A loss is small, and a try costs less than a skip.** So trying is always the better move. Failed runs of the checks never cost anything.
- **You can win points back.** A better answer replaces the old one.

You have one rating for code in each language, and one for technical questions. A solved exercise counts at once. What you skip counts only when you approve.

### The right answers

After two tries, a step can show the answer of its question. `answer_after` changes this number.

The page "Answers", before approve, has all the questions of the story. It shows the answer of each one that you tried. The others wait there until you press `<cr>`.

- When you see an answer, the points you have stay. A new answer does not change them, and does not open the card.
- Seeing an answer without a try of your own counts as a skip.

### Discovery cards

Each exercise has a closed card □. It opens when you solve the exercise, and shows something extra: a trick of the language, or a known mistake with the same cause. You keep your cards in your private profile.

- One card in each story is gold ★. You only know that there is one, not where.
- A card never has something you need to understand the change. Risks and main ideas are always open in the story.
- If the AI wrote your part, its card stays closed. Open the step again with `<leader>vu` and write it.

A complete answer gives points, also after many tries. A right first answer gives more.

### Cards that come back

Two days after a card opens, it comes back on the global view of the next story, with a question and 3 answers. Right: it comes back after 7, 21 and then 60 days. Wrong: you see the card again, and it comes back in 2 days.

- At most one card for each story. If you do not answer, nothing changes.
- It never changes your rating.
- Not when you read fast.

### Your progress

`:Newcode progress` shows:

- Each skill with its rating and level.
- Your last 10 results, and what each one changed.
- Your cards, and when each one comes back.
- This project: the stories, how you read them, who wrote your parts, and how many ideas your answers had.

### Levels

The exercises fit you, from level 1 (new) to 5 (expert). Code has a level for each language, technical questions have one, and business questions have one for each project.

- The first time in a language, the skill asks how well you know it: new, a little, or well.
- Your last 4 results move the level: good ones up, bad ones down.
- At level 1 and 2 you see the plan of the solution in plain words. So you practice the language, not the idea.
- At level 1 the code starts with gaps, at no cost, and you get free notes about the syntax.

The AI that writes the story sees only these levels, never your results or your answers.

It is private: one file in `stdpath("data")/newcode/profile.json`, never in the repository. An answer that you compared yourself, or code without checks, is not measured.

## Swap

Put the cursor in a function of the change and press `<leader>vx`. The AI needs about 10 seconds to prepare the goal and the hints. You can read on.

- The plugin edits the files, not the AI. It saves them without formatting.
- A test counts as a check only if it passes with the code and fails without it.
- It refuses code that was there before the change, code over your limits, and incomplete blocks.
- Press it again on the first function to go back. That needs no AI.

## Checks

The plugin runs one test file and reads the result of each test by its name. These work without setup:

| Tool | Found by |
|---|---|
| Vitest | `node_modules/.bin/vitest` |
| PHPUnit | `vendor/bin/phpunit` |
| Pytest | `.venv`, `venv`, or `python3` in a Python project |
| Node's test runner | any other JavaScript or TypeScript test |

The app can be in a subfolder of the repository. The exit code is never enough: some tools exit with 0 when a test is skipped or does not exist.

### Other projects: let an AI agent set it up

When the plugin cannot run the tests of a project, it tells you. Then:

1. `:Newcode setup` shows a prompt for your AI agent. `y` copies it. With Claude Code you can also run `/newcode-story setup`.
2. The agent finds how the project runs its tests, writes `.newcode/config.json`, and checks it.
3. When you open a story, Neovim shows the exact commands and asks you to allow them.

**Nothing from that file is used before you allow it, and every change asks again.** Until then no test runs in that project, not even with the general rules, because they may be wrong there. The agent cannot allow it, and the command line of the skill does not run it either. `:Newcode approve` asks again.

```json
{
  "tests": [
    {
      "files": "tests/**/*.py",
      "needs": "pyproject.toml",
      "cmd": ["tools/test.sh", "--junitxml={report}", "{path}"],
      "format": "junit"
    }
  ],
  "test_timeout": 30000,
  "always_main": ["**/billing/**"],
  "your_turn": { "max_lines": 8 }
}
```

| Field | Meaning |
|---|---|
| `files` | Pattern for the test files. The first rule that fits is used. |
| `needs` | A file or a list. The command runs in the nearest folder above the test that has it. |
| `cmd` | The program and its arguments, without a shell. |
| `{file}`, `{path}` | The test: full path, or the path from that folder (for containers). |
| `{report}`, `{report_path}` | A file for the report, in the same two ways. |
| `format` | `junit`, `tap` (default) or `teamcity`. |
| `report` | Where the report is, for tools that do not let you choose, like `target/surefire-reports/*.xml`. |
| `env` | Variables for the command. |

A project can also set `test_timeout`, `big_change_files`, `your_turn` and `always_main`. Its protected paths are added to yours, never removed. It cannot change your keys or the AI command.

The file is private, like the rest of `.newcode/`. To share it with your team: `git add -f .newcode/config.json`.

### Rules in your own config

The same rules work in `opts`, for all your projects. Your list replaces the default one, so use a function to keep both:

```lua
opts = function()
  local mine = { { files = "api/tests/**/*.php", needs = "bin/phpunit", cmd = { "bin/phpunit", "--teamcity", "{path}" }, format = "teamcity" } }
  return { tests = vim.list_extend(mine, require("newcode.config").defaults.tests) }
end
```

Stopping `docker exec` does not stop the program inside the container. For PHPUnit, add `"-d", "max_execution_time=150"`, so a loop that never ends stops too.

## Tests of this plugin

```sh
nvim --clean --headless -l tests/run.lua        # all
nvim --clean --headless -l tests/run.lua turn   # one group
```

## License

Apache 2.0, see [LICENSE](LICENSE). Copyright 2026 Ericson Joseph.
