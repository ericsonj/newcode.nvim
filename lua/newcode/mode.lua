-- How the developer reads a story: "learn", with exercises, or "fast", without them.
-- Not every change is for learning, and only the developer knows which one is.
local M = {}

---How many parts to write and questions to answer a story has.
function M.count(story)
  local turns, questions = 0, story.final_question and 1 or 0
  for _, chapter in ipairs(story.chapters) do
    for _, step in ipairs(chapter.steps) do
      turns = turns + (step.your_turn and 1 or 0)
      questions = questions + (step.question and 1 or 0)
    end
  end
  return turns, questions
end

---Hide the exercises in fast mode, and bring them back in the other one. It changes
---only the story in memory: story.json belongs to the AI.
function M.apply(story, mode)
  local fast = mode == "fast"
  if fast == (story.hidden ~= nil) then
    return
  end
  if fast then
    story.hidden, story.final_question = { final = story.final_question }, nil
  else
    story.hidden, story.final_question = nil, story.hidden.final
  end
  for _, chapter in ipairs(story.chapters) do
    for _, step in ipairs(chapter.steps) do
      if fast then
        step.hidden = { your_turn = step.your_turn, question = step.question }
        step.your_turn, step.question = nil, nil
      else
        step.your_turn, step.question, step.hidden = step.hidden.your_turn, step.hidden.question, nil
      end
    end
  end
end

return M
