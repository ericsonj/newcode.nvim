import type { User } from "./types.ts"

const users: User[] = []

export async function findUser(email: string) {
  return users.find((user) => user.email === email)
}

export async function verifyPassword(user: User, password: string) {
  return user.passwordHash === password // demo only, never store passwords like this
}
