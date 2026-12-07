<#
.SYNOPSIS
  Busca segredos no Segura DSM e executa um script com eles como variáveis de ambiente.

.DESCRIPTION
  Modos (variável DSM_MODE):
    cli  - usa o DSM CLI (dsm.exe runb). Integração oficial do DSM.
    api  - usa a API A2A do Segura via OAuth 2.0 (não precisa de binário).
    mock - segredos simulados, para ensaiar sem acesso ao Segura.

  Variáveis vindas das credenciais do Jenkins:
    SENHASEGURA_URL, SENHASEGURA_CLIENT_ID, SENHASEGURA_CLIENT_SECRET
  Modo cli: DSM_APPLICATION, DSM_SYSTEM, DSM_ENVIRONMENT, DSM_TOOL_NAME (padrão: linux), DSM_EXE, DSM_VERBOSE=true
  Modo api: DSM_CREDENTIAL_ID (ID ou identificador da credencial no cofre)
  Opcional: DSM_INSECURE_TLS=true (somente laboratório com certificado autoassinado)

  Garantias: arquivos temporários apagados ao final (mesmo com erro), log mostra só
  os NOMES dos segredos, client secret removido do ambiente antes de rodar o script.
  Compatível com Windows PowerShell 5.1 (o padrão do passo "powershell" do Jenkins).

.EXAMPLE
  & .\scripts\dsm-run.ps1 -Run .\scripts\demo-deploy.ps1
#>
param(
  [Parameter(Mandatory = $true)][string]$Run
)

$ErrorActionPreference = 'Stop'

function Write-Dsm([string]$msg) { Write-Host "[dsm-run] $msg" }

function Require-Env([string[]]$names) {
  foreach ($n in $names) {
    if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($n))) {
      throw "Variável $n não definida"
    }
  }
}

function Set-TlsOptions {
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  if ($env:DSM_INSECURE_TLS -eq 'true') {
    Write-Dsm 'AVISO: validação de certificado TLS desativada (uso só em laboratório)'
    if (-not ('TrustAllCerts' -as [type])) {
      Add-Type @"
using System.Net; using System.Security.Cryptography.X509Certificates;
public class TrustAllCerts : ICertificatePolicy {
  public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; }
}
"@
    }
    [Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCerts
  }
}

# Lê .runb.vars aceitando: KEY=val | export KEY=val | set KEY=val | $env:KEY=val
function Read-RunbVars([string]$path) {
  $result = [ordered]@{}
  foreach ($line in Get-Content -LiteralPath $path) {
    if ($line -match '^\s*(?:export\s+|set\s+|\$env:)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*$') {
      $k = $Matches[1]; $v = $Matches[2]
      if ($v.Length -ge 2 -and (($v.StartsWith("'") -and $v.EndsWith("'")) -or ($v.StartsWith('"') -and $v.EndsWith('"')))) {
        $v = $v.Substring(1, $v.Length - 2)
      }
      $result[$k] = $v
    }
  }
  return $result
}

function Get-SecretsFromCli([string]$workDir) {
  Require-Env @('DSM_APPLICATION', 'DSM_SYSTEM', 'DSM_ENVIRONMENT')
  $exe = $env:DSM_EXE
  if ([string]::IsNullOrWhiteSpace($exe)) { $exe = 'C:\segura\dsm-demo\bin\dsm.exe' }
  if (-not (Test-Path -LiteralPath $exe)) { throw "DSM CLI não encontrado em $exe (defina DSM_EXE ou use DSM_MODE=api)" }
  $tool = $env:DSM_TOOL_NAME
  if ([string]::IsNullOrWhiteSpace($tool)) { $tool = 'linux' }

  # A flag do nome da aplicação varia entre versões: --app-name (doc oficial) ou --application.
  # PowerShell 5.1 trata stderr de executável como erro com 'Stop'; relaxa só aqui.
  $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  $help = (& $exe runb --help 2>&1 | Out-String)
  $ErrorActionPreference = $prev
  $appFlag = '--app-name'
  if ($help -notmatch '--app-name' -and $help -match '--application') { $appFlag = '--application' }
  # Idem para a ferramenta: --tool (CLI atual) ou --tool-name (doc antiga).
  $toolFlag = '--tool'
  if ($help -match '--tool-name') { $toolFlag = '--tool-name' }
  $extra = @()
  if ($env:DSM_VERBOSE -eq 'true') { $extra += '--verbose' }

  $config = Join-Path $workDir 'config.yml'
  @(
    "SENHASEGURA_URL: `"$env:SENHASEGURA_URL`""
    "SENHASEGURA_CLIENT_ID: `"$env:SENHASEGURA_CLIENT_ID`""
    "SENHASEGURA_CLIENT_SECRET: `"$env:SENHASEGURA_CLIENT_SECRET`""
  ) | Set-Content -LiteralPath $config -Encoding ASCII

  Write-Dsm "Aplicação=$env:DSM_APPLICATION | Sistema=$env:DSM_SYSTEM | Ambiente=$env:DSM_ENVIRONMENT | tool=$tool"
  Push-Location $workDir
  $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try {
    & $exe runb $toolFlag $tool $appFlag $env:DSM_APPLICATION --system $env:DSM_SYSTEM `
                --environment $env:DSM_ENVIRONMENT --config $config @extra | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "dsm runb terminou com código $LASTEXITCODE" }
  } finally { Pop-Location; $ErrorActionPreference = $prev }

  $vars = Join-Path $workDir '.runb.vars'
  if (-not (Test-Path -LiteralPath $vars) -or (Get-Item -LiteralPath $vars).Length -eq 0) {
    throw 'O DSM não devolveu segredos (.runb.vars vazio ou ausente). Verifique a autorização A2A e o cadastro de aplicação/sistema/ambiente.'
  }
  return Read-RunbVars $vars
}

function Get-SecretsFromApi {
  Require-Env @('DSM_CREDENTIAL_ID')
  $base = $env:SENHASEGURA_URL.TrimEnd('/')
  $id = $env:DSM_CREDENTIAL_ID

  Write-Dsm 'Solicitando token OAuth 2.0...'
  $tok = Invoke-RestMethod -Method Post -Uri "$base/iso/oauth2/token" -UseBasicParsing `
          -ContentType 'application/x-www-form-urlencoded' `
          -Body @{ grant_type = 'client_credentials'; client_id = $env:SENHASEGURA_CLIENT_ID; client_secret = $env:SENHASEGURA_CLIENT_SECRET }
  if (-not $tok.access_token) { throw 'Falha ao obter token OAuth 2.0' }
  $headers = @{ Authorization = "Bearer $($tok.access_token)" }

  try {
    Write-Dsm "Consultando credencial $id..."
    $resp = Invoke-RestMethod -Method Get -Uri "$base/iso/pam/credential/$id" -Headers $headers -UseBasicParsing
    $c = $resp.credential
    if (-not $c -or -not $c.password) { throw 'Resposta sem senha — confira se a autorização A2A inclui essa credencial' }
    $hostName = $c.hostname
    if (-not $hostName) { $hostName = $c.ip }
    return [ordered]@{ DB_HOST = "$hostName"; DB_USER = "$($c.username)"; DB_PASSWORD = "$($c.password)" }
  } finally {
    try {
      Invoke-RestMethod -Method Delete -Uri "$base/iso/pam/credential/custody/$id" -Headers $headers -UseBasicParsing | Out-Null
      Write-Dsm 'Custódia da credencial liberada'
    } catch { Write-Dsm "AVISO: não foi possível liberar a custódia ($($_.Exception.Message))" }
  }
}

function Get-SecretsFromMock {
  Write-Dsm '[MOCK] Autenticando via OAuth 2.0 ... ok'
  Write-Dsm '[MOCK] Buscando segredos ... ok'
  $mockPassword = $env:MOCK_DB_PASSWORD
  if ([string]::IsNullOrWhiteSpace($mockPassword)) { $mockPassword = 'DemoDb#2026' }
  return [ordered]@{ DB_HOST = 'localhost'; DB_NAME = 'AppPedidos'; DB_USER = 'demo_app'; DB_PASSWORD = $mockPassword }
}

# ----------------------------------------------------------------------------
$mode = $env:DSM_MODE
if ([string]::IsNullOrWhiteSpace($mode)) { $mode = 'cli' }
$mode = $mode.ToLower()

if (-not (Test-Path -LiteralPath $Run)) { throw "Script a executar não encontrado: $Run" }
if ($mode -ne 'mock') { Require-Env @('SENHASEGURA_URL', 'SENHASEGURA_CLIENT_ID', 'SENHASEGURA_CLIENT_SECRET') }

$workDir = Join-Path ([IO.Path]::GetTempPath()) ("dsm-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $workDir | Out-Null
$injected = @()
$exitCode = 0

try {
  Write-Dsm "Modo: $mode | Segura: $env:SENHASEGURA_URL"
  Set-TlsOptions

  switch ($mode) {
    'cli'  { $secrets = Get-SecretsFromCli $workDir }
    'api'  { $secrets = Get-SecretsFromApi }
    'mock' { $secrets = Get-SecretsFromMock }
    default { throw "DSM_MODE inválido: $mode (use cli, api ou mock)" }
  }

  foreach ($k in $secrets.Keys) {
    $val = [string]$secrets[$k]
    # GitHub Actions: registra o valor como segredo para ele aparecer como *** em qualquer log.
    if ($env:GITHUB_ACTIONS -eq 'true' -and $val.Length -ge 4 -and $k -match 'PASSWORD|SECRET|TOKEN|KEY') {
      Write-Host "::add-mask::$val"
    }
    [Environment]::SetEnvironmentVariable($k, $val, 'Process')
    $injected += $k
  }
  Write-Dsm ("Segredos injetados pelo DSM: " + (($injected | Sort-Object) -join ','))
  if ($env:GITHUB_ACTIONS -eq 'true') { Write-Dsm 'Valores sensíveis registrados como máscara no GitHub Actions (::add-mask::)' }

  # Menor privilégio: o script de deploy não precisa da credencial do DSM.
  [Environment]::SetEnvironmentVariable('SENHASEGURA_CLIENT_SECRET', $null, 'Process')

  & $Run
  if ($LASTEXITCODE) { $exitCode = $LASTEXITCODE }
}
catch {
  Write-Host "[dsm-run] ERRO: $($_.Exception.Message)" -ForegroundColor Red
  $exitCode = 1
}
finally {
  Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
  foreach ($k in $injected) { [Environment]::SetEnvironmentVariable($k, $null, 'Process') }
}
exit $exitCode
