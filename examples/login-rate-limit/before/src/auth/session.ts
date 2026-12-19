import type { User } from "./types.ts"

const sessions = new Map<string, string>()

export function createSession(user: User) {
  const id = crypto.randomUUID()
  sessions.set(id, user.id)
  return id
}

export async function deleteSession(sessionId: string) {
  sessions.delete(sessionId)
}
