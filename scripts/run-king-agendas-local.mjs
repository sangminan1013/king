import { spawn, spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const flutterDir = fileURLToPath(new URL('../flutter_app/', import.meta.url))
const shell = process.platform === 'win32'

async function main() {
  const status = spawnSync('supabase', ['status', '-o', 'json'], {
    cwd: root,
    encoding: 'utf8',
    shell,
  })
  if (status.error || status.status !== 0) {
    throw new Error('로컬 Supabase가 시작되지 않았습니다. 저장소 루트에서 supabase start를 실행해 주세요.')
  }

  const settings = JSON.parse(status.stdout)
  const url = new URL(settings.API_URL)
  if (url.protocol !== 'http:' ||
      !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname) ||
      url.username || url.password || url.pathname !== '/' ||
      url.search || url.hash) {
    throw new Error('로컬 Supabase 주소가 필요합니다. supabase status의 API URL을 확인해 주세요.')
  }
  // The CLI only provides these public client keys to Flutter.
  const key = settings.ANON_KEY ?? settings.PUBLISHABLE_KEY
  if (typeof key !== 'string' || !/^[A-Za-z0-9_.-]+$/.test(key)) {
    throw new Error('로컬 Supabase의 공개 키를 가져오지 못했습니다.')
  }

  let response
  try {
    response = await fetch(new URL('/functions/v1/server/health/agendas', url), {
      headers: { apikey: key, Authorization: `Bearer ${key}` },
      signal: AbortSignal.timeout(12_000),
    })
  } catch {
    throw new Error('로컬 Edge Function에 접속하지 못했습니다. supabase functions serve server를 실행해 주세요.')
  }
  const health = await response.json().catch(() => ({}))
  if (health?.error?.code === 'AGENDA_SCHEMA_REQUIRED') {
    throw new Error('로컬 DB에 연속 안건 마이그레이션이 없습니다. supabase migration up --local을 실행해 주세요.')
  }
  if (response.status === 401 || response.status === 403) {
    throw new Error('로컬 Edge Function이 공개 키를 거부했습니다. 로컬 Supabase와 functions serve가 같은 프로젝트에서 실행 중인지 확인해 주세요.')
  }
  if (!response.ok || health?.roomAgendas !== true) {
    throw new Error('연속 안건용 Edge Function이 실행되지 않았습니다. 이 브랜치에서 supabase functions serve server를 다시 실행해 주세요.')
  }

  console.log(`연속 안건 서버 확인 완료: ${url.origin}`)
  const child = spawn('flutter', [
    'run', '-d', 'chrome',
    `--dart-define=SUPABASE_URL=${url.origin}`,
    `--dart-define=SUPABASE_ANON_KEY=${key}`,
  ], { cwd: flutterDir, stdio: 'inherit', shell })
  child.on('error', () => {
    console.error('Flutter를 실행하지 못했습니다. Flutter가 PATH에 있는지 확인해 주세요.')
    process.exitCode = 1
  })
  child.on('exit', (code) => { process.exitCode = code ?? 1 })
}

main().catch((error) => {
  console.error(error.message)
  process.exitCode = 1
})
