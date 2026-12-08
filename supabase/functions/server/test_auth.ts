export function base64Url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

export function jwtPayload(user: string, header: object): string {
  const encode = (value: object) => base64Url(new TextEncoder().encode(JSON.stringify(value)))
  return `${encode(header)}.${encode({
    sub: user, role: 'authenticated', aud: 'authenticated', exp: Math.floor(Date.now() / 1000) + 60,
  })}`
}

// The Auth HTTP fixture stands in for verification of symmetric project keys.
export function mockToken(user: string): string {
  return jwtPayload(user, { alg: 'HS256', typ: 'JWT' }) + '.AA'
}

export function mockAuthUser(authorization: string | null): string {
  const payload = authorization?.split('.')[1] ?? ''
  return JSON.parse(atob(payload.replace(/-/g, '+').replace(/_/g, '/'))).sub
}
