# Story format (draft, version 1)

A session has two files. Each file has one writer, so they never overwrite each other.

| File | Writer | Reader | Content |
|---|---|---|---|
| `.newcode/<id>/story.json` | AI agent | plugin | the explanation of the change |
| `.newcode/<id>/record.json` | plugin | AI agent | what you understood, wrote, asked and skipped |

The `.newcode/` folder stays out of git by default. Set `record = "git"` to share it.

Full example: [story.json](examples/login-rate-limit/story.json) and [record.json](examples/login-rate-limit/record.json).

## story.json

```
story
├── version, id, revision, title
├── base                 commit hash to compare with
├── overview             the global view
│   ├── summary
│   ├── decisions[]      title, why
│   ├── watch_out[]
│   └── map              nodes[], edges[]
├── chapters[]
│   ├── id, title
│   ├── steps[]          main steps, required
│   └── details[]        summary + code, optional to read
├── final_question       ask, ideas[]
└── follow_ups[]
```

### Step

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Never changes, so the record stays valid. |
| `revision` | yes | Goes up when the AI changes the step. You then read it again. |
| `title`, `text` | yes | The story. `text` is Markdown. |
| `code` | yes | The lines this step explains. Can be empty. |
| `rule` | no | Why it is always a main step: `data`, `security` or `public_api`. |
| `concept` | no | A technical idea to learn: `title`, `text`. |
| `question` | no | The AI asks you: `ask`, `ideas[]`, `level` (1 to 5, without it 2), and `kind`: `technical` (default) or `business`. The final question has the same fields. |
| `your_turn` | no | You write this part. |

### Card

`your_turn`, each `question` and `final_question` can have a `card`, which opens when the developer solves that exercise.

| Field | Meaning |
|---|---|
| `title`, `text` | The extra knowledge. At most 40 words. |
| `gold` | `true` for exactly one card of the story: the most surprising one. |
| `review` | A question to remember it some days later, without the story: `ask`, three `answers`, and `right` (1, 2 or 3). The plugin mixes the order. |

### Code

Names between backticks in `text`, like `isBlocked()`, are links too, when the code of the step has only one place for them. The definition wins over the places that use it.

The story points at code by its text, not by line number. Line numbers break as soon as you write your part.

```json
{ "file": "src/config.ts", "from": "export const loginLimit = {", "to": "}" }
```

- `from` is the full first line, with its spaces. It must appear once in the file. If it repeats, use several lines: `"    public function a(): int\n    {"`.
- `to` is the full last line: the first match at or after the end of `from`. Without `to`, the entry is only `from`.
- Without `from`, it is the whole file. Binary files are always explained this way.
- `note` says in a few words what this place does. The story shows it below the link.
- `"side": "old"` points at deleted lines, in the `base` version of the file.

### Your turn

In this step, the first `code` entry marks the place to write: `from` is the line just before the `stub`, and `to` is the line just after it. The plugin replaces only what is between them.

| Field | Meaning |
|---|---|
| `goal` | What the code is for, and what must be true. |
| `given[]` | The values that the developer can use: `name`, `means`. |
| `examples[]` | `input` and `result`, at least 2. |
| `pseudo[]` | The plan in plain words, one line for each decision. Only at level 1 and 2. |
| `level` | From 1 (easy) to 5 (hard). Without it, 2. |
| `syntax[]` | Free notes about the language: `code`, `means`. |
| `stub` | The line the AI leaves in the file. You replace it with your code. |
| `hints[]` | Help, one at a time. |
| `solution[]` | The AI version, one string per line. Shown only after you finish, or as the last help. |
| `gaps[]` | Parts of `solution` to leave blank: `find`, `ask`. Each `find` appears once. In the file they look like `_1_`, `_2_`. |
| `compare` | What is different in the AI version, and what it costs. |
| `checks` | Test `file` and `tests[]` names. Run on save. A test that is skipped or does not exist never counts as passed. |

## record.json

| Field | Meaning |
|---|---|
| `status` | `open`, `sent_back` or `approved`. A new `revision` of the story opens it again. |
| `note` | What you want the AI to change, when you send it back. |
| `approved_at`, `not_explained` | When you approved, and what the story did not explain at that moment. |
| `mode` | `learn` or `fast`: with the exercises of the story, or without them. |
| `steps` | For each step: `todo`, `understood` or `skipped`, and the revision you read. |
| `turns` | Who wrote it, if the checks passed, which ones failed, how many tries and failed runs, the most help used (`body`, `hints`, `gaps`, `ai`) and how many hints, which version you kept, your note. `draft`: your code that was not finished when you changed to fast. |
| `swap` | `from`: turns of the story that the AI wrote, because you chose other code. `turns[]`: the new ones, with `to` (the step), `code` and `turn`. |
| `seen` | The answers that the developer saw: `at`, `ask` (the question at that moment) and `tries` before it. The name is `question:` and the step id, or `final`. |
| `cards` | The cards that are open, with the moment when they opened. |
| `review` | The old card that came back in this story: its `key`, `right` (the answer was right) and `at`. Only one for each story. |
| `questions[]` | `from`: `ai` or `developer`. `step`, `ask`, `answer`. For a question of the AI also `ideas_found`, `first_found` and `best_found` (how many ideas the first and the best answer had), `feedback`, `tries`, `earlier[]` (every answer before this one), `compared_by`: `ai` or `developer`, and `after_answer`: written after seeing the right answer, so it does not count. |
| `final_question` | The same fields for your answer, and `ai_is_wrong`: your note if the AI is wrong. |

## What the plugin checks without AI

The plugin compares the story with the real `git diff`, new files included. If a check fails, it shows the problem.

1. **Nothing is hidden.** Every added line belongs to a step or a detail. A deletion with no new line beside it needs its own `"side": "old"` entry. The rest is listed as "not in the story". Lines where only spaces changed need no explanation, like with `git diff -w`: the plugin says how many there are in each file.
2. **Protected paths.** Code in an `always_main` path cannot be a detail.
3. **Anchors work.** Each `from` is found once. Each gap is found once.
4. **Your turn fits.** The solution respects `max_lines` and `max_words`, and the stub is alone between `from` and `to`.
5. **Links work.** Step ids are unique, the map and questions point to real steps, and each check has its test.

## Safety

- The story never contains commands. They live in your config, or in `.newcode/config.json`, which is used only after you see the commands and allow them. The plugin runs them without a shell.
- `file` must stay inside the repository.
- Claude, when the plugin calls it, can only read the project. It skips your hooks and plugins, keeps your permission rules, and never reads `.env` files.

## Loop

1. You send the session back. The plugin saves `record.json`.
2. The AI reads it, changes the code and `story.json`, and raises `revision` on the steps it changed.
3. The plugin asks you to read only those steps again.
