import assert from "node:assert/strict"
import { mock, test } from "node:test"
import { login } from "./login.ts"
import { isBlocked, recordFailure } from "./rate-limit.ts"

mock.timers.enable({ apis: ["Date"] })

test("no failures: allowed", () => {
  assert.equal(isBlocked("none"), false)
})

test("5 failures in a minute: blocked", () => {
  for (let i = 0; i < 5; i++) recordFailure("five")
  assert.equal(isBlocked("five"), true)
})

test("5 old failures: allowed", () => {
  for (let i = 0; i < 5; i++) recordFailure("old")
  mock.timers.tick(60_001)
  assert.equal(isBlocked("old"), false)
})

test("the 6th wrong password gets 429", async () => {
  const req = { ip: "10.0.0.1", email: "ana@example.com", password: "wrong" }
  for (let i = 0; i < 5; i++) {
    await assert.rejects(login(req), { status: 401 })
  }
  await assert.rejects(login(req), { status: 429 })
})
