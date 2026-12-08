param(
    [ValidateSet('android', 'web')]
    [string]$Platform = 'android'
)

$ErrorActionPreference = 'Stop'
$qaRepo = Split-Path -Parent $PSScriptRoot
$qaSource = Join-Path $qaRepo 'flutter_app'
if ($Platform -eq 'android') {
    # Gradle rejects some non-ASCII workspace paths on Windows.
    $qaStage = Join-Path ([System.IO.Path]::GetTempPath()) ("king-qa-android-" + [guid]::NewGuid().ToString('N'))
} else {
    $qaStage = Join-Path $PSScriptRoot '.runtime/flutter'
}
New-Item -ItemType Directory -Path $qaStage -Force | Out-Null
foreach ($qaFile in @('assets', 'lib', 'web', 'test', 'pubspec.yaml', 'pubspec.lock', 'analysis_options.yaml', 'l10n.yaml')) {
    Copy-Item -LiteralPath (Join-Path $qaSource $qaFile) -Destination $qaStage -Recurse -Force
}
Push-Location $qaStage
try {
    if ($Platform -eq 'android') {
        flutter create --no-pub --platforms=android --org org.kingqa --project-name king .
        if ($LASTEXITCODE -ne 0) { throw 'Flutter Android runner generation failed.' }
        $qaManifest = Join-Path $qaStage 'android/app/src/debug/AndroidManifest.xml'
        $qaXml = Get-Content -Raw -LiteralPath $qaManifest
        $qaXml.Replace('</manifest>', '<application android:usesCleartextTraffic="true" /></manifest>') |
            Set-Content -LiteralPath $qaManifest -Encoding UTF8
        flutter build apk --debug --dart-define=SUPABASE_URL=http://10.0.2.2:6785 --dart-define=SUPABASE_ANON_KEY=qa-local-public-key
        if ($LASTEXITCODE -ne 0) { throw 'Flutter Android build failed.' }
        Write-Output (Join-Path $qaStage 'build/app/outputs/flutter-apk/app-debug.apk')
    } else {
        flutter build web --dart-define=SUPABASE_URL=http://127.0.0.1:6785 --dart-define=SUPABASE_ANON_KEY=qa-local-public-key
        if ($LASTEXITCODE -ne 0) { throw 'Flutter web build failed.' }
    }
} finally {
    Pop-Location
}
