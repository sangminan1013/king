import type { KingPersonality } from './personalities.ts'
import { assertPrivateReasons } from './privacy.ts'

type VerdictText = { title: string; summary: string; reasons: Array<{ title: string; detail: string }> }
export type LocalizedVerdictText = Record<'en' | 'ko', VerdictText>

const refusal: Record<KingPersonality, [string, string]> = {
  wise: ['경솔히 판단하지 않겠노라. 안건에 맞는 선택지와 그 까닭을 더 들려주면 다시 살피겠다.', 'We shall not rule in haste. Bring us a relevant option and its reasons, and we shall weigh them carefully.'],
  iron: ['판결을 보류한다. 판단할 근거가 부족하다. 실행할 선택지와 조건을 명확히 제시하라.', 'Ruling withheld. The evidence is insufficient. State a feasible option and its constraints.'],
  festive: ['흥겨운 자리에도 제대로 된 안건은 있어야지! 판단할 만한 선택지를 가져오면 다시 어전을 열겠노라.', 'Even a splendid court needs something to decide! Bring us a relevant option, and let the council resume.'],
  sentimental: ['마음을 헤아리고 싶으나, 아직 판단할 이야기가 부족하구나. 원하는 바와 그 까닭을 조금 더 들려다오.', 'We wish to hear your hearts, but there is too little to decide. Tell us what you hope for and why.'],
  tyrant: ['이걸로는 못 정한다! 판단할 만한 선택지와 이유부터 가져오너라.', 'We cannot rule on this! Bring us a real option and a reason.'],
}

export function insufficientVerdict(king: KingPersonality): LocalizedVerdictText {
  const [ko, en] = refusal[king]
  return {
    ko: { title: '판결을 내리기에 정보가 부족합니다', summary: ko, reasons: [
      { title: '판결 보류', detail: '현재 의견만으로는 안건에 맞는 결정을 내릴 수 없습니다.' },
      { title: '선택지 필요', detail: '안건에 직접 관련된 구체적인 선택지를 제시해 주세요.' },
      { title: '근거 필요', detail: '선택 이유나 시간, 예산 등 중요한 조건을 알려 주세요.' },
    ] },
    en: { title: 'Not enough information to issue a ruling', summary: en, reasons: [
      { title: 'Ruling withheld', detail: 'The submitted opinions do not support a decision on this topic.' },
      { title: 'Relevant options needed', detail: 'Provide a concrete option that addresses the topic.' },
      { title: 'Supporting details needed', detail: 'Explain the reasons or important constraints such as time and budget.' },
    ] },
  }
}

const textSchema = {
  type: 'object', additionalProperties: false, required: ['title', 'summary', 'reasons'],
  properties: {
    title: { type: 'string' },
    summary: { type: 'string' },
    reasons: { type: 'array', minItems: 3, maxItems: 3, items: {
      type: 'object', additionalProperties: false, required: ['title', 'detail'],
      properties: { title: { type: 'string' }, detail: { type: 'string' } },
    } },
  },
}

export const localizedVerdictSchema = {
  type: 'object', additionalProperties: false, required: ['en', 'ko'],
  properties: { en: textSchema, ko: textSchema },
}

export function parseLocalizedVerdict(raw: string): LocalizedVerdictText {
  const parsed = JSON.parse(raw)
  function read(value: unknown, lang: 'en' | 'ko'): VerdictText {
    const clean = (text: unknown, max: number) => {
      if (typeof text !== 'string' || !text.trim()) throw new Error('Missing verdict text')
      return Array.from(text.trim()).slice(0, max).join('')
    }
    if (!value || typeof value !== 'object') throw new Error('Missing verdict translation')
    const data = value as Record<string, unknown>
    if (!Array.isArray(data.reasons) || data.reasons.length !== 3) {
      throw new Error('Expected three reasons in both languages')
    }
    const result = {
      title: clean(data.title, 120),
      summary: clean(data.summary, 300),
      reasons: data.reasons.map((r) => ({ title: clean(r?.title, 80), detail: clean(r?.detail, 240) })),
    }
    const text = [result.title, result.summary, ...result.reasons.flatMap((r) => [r.title, r.detail])]
    if (/\p{Script=Hangul}/u.test(text.join(" ")) !== (lang === "ko")) {
      throw new Error('Verdict languages did not match the requested translations')
    }
    assertPrivateReasons(result.reasons)
    return result
  }
  return { en: read(parsed?.en, 'en'), ko: read(parsed?.ko, 'ko') }
}
