[CmdletBinding()]
param([switch]$PackageExisting, [switch]$PrivateOwner)

$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath (Join-Path $PSScriptRoot '..')
try {
    if (!$PackageExisting) {
        flutter pub get
        if ($LASTEXITCODE) { throw 'Flutter package resolution failed.' }
        flutter build windows --release --no-pub -t lib/main_desktop.dart
        if ($LASTEXITCODE) { throw 'Windows build failed.' }
        dotnet publish tool/statement_pdf/PayaboPdf.csproj -c Release -o build/statement_pdf --nologo
        if ($LASTEXITCODE) { throw 'Offline PDF reader build failed.' }
        dart build cli -t bin/payabo_mcp.dart -o build/agent --verbosity=warning
        if ($LASTEXITCODE) { throw 'MCP build failed.' }
        if ($PrivateOwner) {
            dart build cli -t bin/starling_owner.dart -o build/owner --verbosity=warning
            if ($LASTEXITCODE) { throw 'Private owner build failed.' }
            dart build cli -t tool/starling_setup.dart -o build/owner_setup --verbosity=warning
            if ($LASTEXITCODE) { throw 'Private setup build failed.' }
        }
    }
    $release = 'build/windows/x64/runner/Release'
    Copy-Item -LiteralPath 'build/statement_pdf/PayaboPdf.exe' -Destination "$release/PayaboPdf.exe" -Force
    $config = Get-Content -LiteralPath 'windows/flutter/ephemeral/generated_config.cmake' -Raw
    if ($config -notmatch 'FLUTTER_TARGET=[^"]*main_desktop[.]dart"') { throw 'Build the offline target first.' }
    Copy-Item -LiteralPath 'build/agent/bundle/bin/payabo_mcp.exe' -Destination "$release/PayaboMcp.exe" -Force
    $paths = @("$release/Payabo.exe", "$release/PayaboMcp.exe", "$release/PayaboPdf.exe", "$release/flutter_windows.dll", 'docs/desktop/PDF-NOTICES.txt',
               "$release/data", "$release/native_assets.json", 'docs/desktop/starling-example.csv',
               'docs/desktop/README.md','docs/desktop/categories.md','docs/desktop/agent-tools.md','docs/desktop/insights-example.csv', 'assets/fonts/OFL.txt')
    $archive = 'build/Payabo-Desktop-M5.16-x64.zip'
    Compress-Archive -LiteralPath $paths -DestinationPath $archive -CompressionLevel Fastest -Force
    Get-FileHash -LiteralPath $archive -Algorithm SHA256
    if ($PrivateOwner) {
        $ownerArchive = 'build/Starling-Owner-M5.16-x64.zip'
        Copy-Item -LiteralPath 'build/owner_setup/bundle/bin/starling_setup.exe' -Destination 'build/owner_setup/StarlingSetup.exe' -Force
        Compress-Archive -LiteralPath @('build/owner/bundle/bin/starling_owner.exe', 'build/owner_setup/StarlingSetup.exe', 'docs/desktop/starling-owner.md', 'docs/desktop/monzo-owner.md') -DestinationPath $ownerArchive -Force
        Get-FileHash -LiteralPath $ownerArchive -Algorithm SHA256
    }
} finally {
    Pop-Location
}
