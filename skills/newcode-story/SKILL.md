---
name: newcode-story
description: >
  Writes the story of a code change for newcode.nvim (.newcode/<id>/story.json), so the developer understands it step by step in Neovim, and checks it until nothing is hidden.
  Trigger: when the user runs /newcode-story, asks for a "story" of a change, asks to explain a change in newcode, asks to set up newcode for a project, or asks to implement something "with a story".
license: Apache-2.0
metadata:
  author: ericsonj
  version: "1.1"
---

## Goal

The developer must **understand the change**, not only receive it. The change can be huge: they need the main ideas and the global view first. Details are optional.

You write the story. The plugin compares it with `git diff` and shows everything you did not explain.

## When to Use

| Situation | Do |
|---|---|
| The user asks for a new change, with a story | Implement it, then write the story |
| The change already exists (not committed, or a branch) | Write only the story |
| `/newcode-story setup`, or the tests of the project are not known | Write the project settings, see "Set up a project" |
| `/newcode-story update <id>`, or the code changed after the story | Update the story, see "Update a story" |

## Commands

```bash
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" rules                           # limits, paths, test command, HEAD
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" check .newcode/<id>/story.json  # is everything explained?
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" prove .newcode/<id>/story.json  # is "your turn" possible?
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" know <language> <new|little|well>  # only what the developer told you
```

Exit code 0 means fine. Any other code means: read the text, fix, run again.

## Workflow

1. **Run `rules`.** Follow what it prints. If the level of the language is a guess or is missing, ask once: "How well do you know <language>: new, a little, or well?" Then run `know`. If there are files not committed and the user asks for a *new* change, stop and ask: commit them first, or include them in the story? If a file that looks like a secret is in the list, never open it: see "Secrets".
2. **Choose `base`.** New or not committed change: the HEAD hash from before the change. Branch: `git merge-base HEAD <main branch>`. It must be a hash.
3. **Implement** the complete change, with its tests. Run the tests. They must pass before you continue.
4. **Read** [the format](references/story-format.md) and [the example](assets/example-story.json).
5. **Read the whole diff again**, new files included, secrets left out. Write the story from the code that exists, not from your plan.
6. **Write** `.newcode/<id>/story.json`. `<id>` is short, like `login-rate-limit`.
7. **Prepare "your turn"**: move the real code to `solution`, and leave the `stub` in the file.
8. **Run `check`, then `prove`.** Fix until both exit with 0.
9. **Tell the user**, in a few lines: the story is ready, open it with `<leader>vv`, which step is theirs, that the tests of that step fail until they write it or choose "fast", and anything you could not prove.

Never commit. Never create or edit `record.json`: it belongs to the plugin.

## Critical Patterns

### Secrets

A secret is a password, a token, an API key, a private key, or a connection text with a password inside. The story is plain text: the developer can share it, or commit it by mistake.

- **Never open a file that looks like a secret**: `.env`, `.env.*`, `*.secrets`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, `credentials*`, `auth.json`, `.npmrc`, anything in `.ssh/`. Its name is enough. `git status` and `git diff --stat` show names, not content.
- Read the diff without them: `git diff <base> -- . ':(exclude,glob)**/.env*' ':(exclude,glob)**/*.key'`.
- If the change touches one of them, stop and ask the user how to explain it. Its entry has no `from`, and its text never quotes it.
- **Mask every secret you see anyway**, in a changed line or in the output of a command: write `<secret>` in its place. Never copy the value into any field (`text`, `concept`, `hints`, `gaps`, `solution`, `card`, `ideas`), and never into your answer to the user.
- `from` and `to` are exact lines, so never choose a line with a secret. Start one line earlier, or end one line later.
- Never choose code with a secret for "your turn".
- A secret written in the code is a risk. Put it in `watch_out` with the file and the line, masked, and tell the user.

### Story order

Order by understanding, not by file:

1. **Why**: the problem today. No code.
2. **Ground**: data, config, types.
3. **Parts**: each new piece, alone.
4. **The decision**: the rule at the heart of the change. This is usually "your turn".
5. **Connection**: where the old code uses the new parts.
6. **Proof**: the tests.

Leave out what the change does not have.

### Main step or detail

| Main step | Detail |
|---|---|
| A decision, a new behavior, a risk | Renames, imports, formatting, generated files |
| Always: changes or deletes stored data (`rule: "data"`) | The same edit repeated in many files |
| Always: login, permissions, secrets (`rule: "security"`) | |
| Always: a public API (`rule: "public_api"`) | |

- Aim for **3 to 8 main steps**, also in a huge change. With more, group: one step can point to code in many files.
- More than 8 steps or 10 files: use chapters. A chapter can have only details.
- A detail says honestly what it contains. If you doubt, it is a main step.

### Text

- Write in the language the user uses with you. Short sentences, common words. Explain each technical word once, in `concept`.
- One idea per step, at most 80 words. The panel is narrow.
- The developer can read a story fast, without exercises. So `text` never says "you write it": that belongs in `goal`.
- Say **why**, and what it costs. The code already says what.
- Every claim must be true in the code. Open the file and check it.
- `summary`: what is different now for a user of the system, in 2 to 4 sentences.
- `decisions`: what you chose, and why not the obvious alternative.
- `watch_out`: real limits and risks of this change. Never leave out one you know.
- `question`: ask about a consequence ("what if we run two servers?"), not about a name or a number in the text.
- `final_question`: about the behavior of the whole change. Each idea points to the step that explains it.

### Map

Boxes are the parts that changed, plus the unchanged parts they need (without `step`). An arrow means "calls" or "reads". At most 12 boxes: in a huge change, one box for each chapter or module.

### Your turn

- `rules` says who picks. `ai`: you pick. `rules`: only in the `always` paths. `me`: propose 2 or 3 places with a reason, then **stop and wait for the user's choice**.
- Always prepare the exercise. In Neovim the developer chooses between "learn" and "fast", and in fast mode the plugin puts your `solution` in the file.
- Pick the code where a wrong decision hurts most, not the longest and not the easiest. One turn for each story, two at most.
- **Only code that you wrote in this change.** Never replace code that the developer wrote. For a change that is already committed, ask first.
- The place must be one block: `from` ends with the line just before the body, and `to` is the line just after it. In Python, `to` can be the empty line after the function.
- The stub must compile and fail when it runs:

| Language | Stub |
|---|---|
| TypeScript, JavaScript | `throw new Error("newcode: your turn")` |
| PHP | `throw new \LogicException('newcode: your turn');` |
| Python | `raise NotImplementedError("newcode: your turn")` |
| Lua | `error("newcode: your turn")` |
| Go | `panic("newcode: your turn")` |
| Rust | `todo!("newcode: your turn")` |

- `goal`: first what this code is for, and who calls it. Then what must be true. It does not say how.
- `given`: every value the developer needs (parameters, constants, lists), with a few words about each one. Nobody should search the file to understand the exercise.
- `examples`: 2 to 4, with real values. One is at the limit, where a wrong answer is most likely. Run the solution in your head for each one: a wrong example is worse than none.
- `pseudo`: required at level 1 and 2, not allowed above. The plan in plain words, one short line for each decision. No code and no function names, or there is nothing left to do. `check` refuses a line of the solution.
- `hints`: from general to specific. The last one still does not give the code.
- `gaps`: 2 to 4 blanks, only on decisions (a limit, a comparison, an order). `ask` is the question that the blank answers.
- `checks`: 2 to 5 tests. At least one must catch the most likely wrong answer. Use the exact test names. In PHPUnit, that is the method name, without the data set.
- `rules` says `test command: none`, or the tests of this project run in another way: do "Set up a project" first. If that is not possible, leave out `checks`, and tell the user that nothing verifies that step.

### Level

`rules` prints the level of the developer for each skill. An exercise that fits is solved about 7 of 10 times. `check` refuses one that is more than 1 level away, or too big for its level. Set `level` on `your_turn`, on each `question` and on `final_question`.

| Level | Code | Question |
|---|---|---|
| 1 | 1 to 3 lines to think about. The plugin starts with the gaps, so they are required | One idea, up to 20 words, with a concrete example |
| 2 | up to 5 lines | Up to 2 ideas, up to 30 words |
| 3 | up to the limit of the config | A consequence of the change |
| 4, 5 | a rule with edge cases | Compare options, or what can go wrong |

- At level 1 and 2 add `syntax`: 2 to 5 notes about the language that the exercise needs, compared with a language the developer knows. They are free help, and never the answer.
- Say the true level. If you call a hard exercise easy, the developer fails, and the level goes down for no reason.

### Cards

Each exercise has a `card`: the reward that opens when the developer solves it. `check` wants one for each exercise, and exactly one with `gold: true`.

- It gives **extra** knowledge: why the language works like this, a famous bug with the same cause, where an idea comes from. At most 40 words.
- Never put a risk or a main idea of the change in a card. If the developer needs it, it belongs in `text` or `watch_out`.
- It must be true. If you are not sure about a name, a date or a number, leave it out or check it. Say when something is only a story.
- It must fit the exercise, so it feels like an answer to it. Something that is the same in every project is boring.
- `gold` is the one that surprises most. Put it in a different exercise each time, also in the hard ones.
- `review` asks for the idea, not for a date or a name. The two wrong answers must look possible. It comes back days later, without the story, so the question must make sense alone. The plugin mixes the order of the answers.

### Technical and business questions

- `kind: "technical"` asks about the code: what happens, what if, what does it cost.
- `kind: "business"` asks about the people who use it: who notices, what changes for them, why it matters. Each story has at least one, if the change touches something that a person can see.
- Ask only about facts that are in the request, the code or the documents. Never invent a business rule.

### Code entries

- `from` and `to` are complete lines, copied exactly, with their spaces.
- `from` must appear once in the file. If it repeats (like `    {` in PHP), use several lines: `"    public function a(): int\n    {"`.
- `note`: 2 to 6 words that say what this place does, like "saves the answer". Write it in each entry of a step with more than one, so the developer knows where to go.
- Put names of functions between backticks in `text`: `isBlocked()`. The plugin makes them links to the code of the step.
- Deleted lines with nothing new beside them need `"side": "old"`.
- `check` says `Only spaces changed` for lines that need no explanation. But spaces can change what the code does: the indentation in Python or YAML, or a text in quotes. Then explain those lines in a step.
- Without `from`, the entry is the whole file. Do not use it to hide: a whole file as a detail needs a true summary.

## Set up a project

When the plugin does not know how to run the tests, or the user asks for the settings:

1. Run `setup` and follow the instructions it prints. They end with a correct `.newcode/config.json`.
2. `prove` runs nothing until the user allows the file. Run `check`, then ask the user to open the story with `<leader>vv` and allow the commands. After that, run `prove`.

```bash
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" setup                       # instructions for this project
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" settings <test file>        # mistakes, and the exact command
nvim --clean --headless -l "${CLAUDE_SKILL_DIR}/scripts/story.lua" read junit <report file>    # tests that the plugin finds
```

Never write in the folder where Neovim saves what the user allowed. Only the user allows commands.

## Update a story

1. Read `record.json`. It says what the developer thinks:
   - `status: "sent_back"` with `note`: this is the request. Do it.
   - `questions` and `final_question`: ideas that were not found, or `ai_is_wrong`, show where the story is not clear. Improve that text.
   - `seen`: the developer asked for these answers. With few ideas found, the text of the step is probably not clear.
   - `swap`: the developer chose to write other code. Move `your_turn` to that step in the story, and keep their code.
   - `turns` with `note` or failed checks: the goal or the tests may be wrong. Check them before you blame the developer.
2. Keep every `id`. Raise `revision` in the story and in each step whose code or text changed, and only in those.
3. Never put the stub back over code the developer wrote.
4. Run `check` again. `prove` only works while the stub is in the file.

## Resources

- **Format**: [references/story-format.md](references/story-format.md)
- **Example**: [assets/example-story.json](assets/example-story.json)
