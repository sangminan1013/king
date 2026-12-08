export const modelOutputLimits = {
  preprocessing: 6000,
  decision: 1200,
  narration: 1400,
} as const

export class ModelHttpError extends Error {
  constructor(stage: string, readonly status: number) {
    super(`${stage} request failed: ${status}`)
  }
}

// Share one retry across all stages. Completed stages are never repeated.
export const createModelRetry = (signal: AbortSignal) => {
  let available = true
  return async <T>(operation: () => Promise<T>): Promise<T> => {
    signal.throwIfAborted()
    try {
      return await operation()
    } catch (error) {
      if (!available || !(error instanceof ModelHttpError) ||
        ![500, 502, 503, 504].includes(error.status)) throw error
      available = false
      await new Promise((resolve) => setTimeout(resolve, 500))
      signal.throwIfAborted()
      return await operation()
    }
  }
}
