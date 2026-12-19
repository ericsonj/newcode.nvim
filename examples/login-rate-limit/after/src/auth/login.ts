import { HttpError } from "../http.ts"
import { isBlocked, recordFailure } from "./rate-limit.ts"
import { createSession, deleteSession } from "./session.ts"
import type { LoginRequest } from "./types.ts"
import { findUser, verifyPassword } from "./users.ts"

export async function login(req: LoginRequest) {
  const key = `${req.ip}:${req.email}`
  if (isBlocked(key)) {
    throw new HttpError(429, "Too many attempts")
  }

  const user = await findUser(req.email)
  if (!user || !(await verifyPassword(user, req.password))) {
    recordFailure(key)
    throw new HttpError(401, "Wrong email or password")
  }

  return createSession(user)
}

export async function logout(sessionId: string) {
  await deleteSession(sessionId)
}
