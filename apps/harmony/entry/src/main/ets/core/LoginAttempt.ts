export const callbackPrefix: string = 'aimonotes://auth/callback?'

export function browserCode(link: string): string {
  if (!link.startsWith(callbackPrefix)) return ''
  const match = /^code=(\d{8})$/.exec(link.slice(callbackPrefix.length))
  return match ? match[1] : ''
}

export function activeVerifier(saved: string, now: number): string {
  const parts = /^(\d{13}):([a-f0-9]{64})$/.exec(saved)
  if (!parts) return ''
  const age = now - Number(parts[1])
  // Authorization can take ten minutes. The return code then lasts 90 seconds.
  return age >= 0 && age < 690000 ? parts[2] : ''
}
