import { loginLimit } from "../config.ts"

const failures = new Map<string, number[]>()

export function recordFailure(key: string) {
  const times = failures.get(key) ?? []
  failures.set(key, [...times, Date.now()])
}

export function isBlocked(key: string): boolean {
  throw new Error("newcode: your turn")
}
