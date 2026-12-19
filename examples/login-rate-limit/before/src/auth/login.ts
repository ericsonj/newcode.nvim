import { createSession, deleteSession } from "./session.ts"
import type { LoginRequest } from "./types.ts"
import { findUser, verifyPassword } from "./users.ts"

export async function login(req: LoginRequest) {
  const user = await findUser(req.email)
  if (!user || !(await verifyPassword(user, req.password))) {
    throw new Error("Wrong email or password")
  }

  return createSession(user)
}

export async function logout(sessionId: string) {
  await deleteSession(sessionId)
}
