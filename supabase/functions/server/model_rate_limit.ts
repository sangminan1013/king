export class ModelRateLimit extends Error {
  readonly retryAfter: number

  constructor(response: Response) {
    super('OpenRouter rate limit')
    const header = response.headers.get('Retry-After')?.trim()
    const seconds = header && /^\d+$/.test(header)
      ? Number(header)
      : (Date.parse(header ?? '') - Date.now()) / 1000
    this.retryAfter = Number.isFinite(seconds) ? Math.max(1, Math.min(3600, Math.ceil(seconds))) : 15
  }
}
