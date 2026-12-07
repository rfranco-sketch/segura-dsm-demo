<#
  "Deploy" da aplicação de exemplo no SQL Server, usando o login e a senha
  entregues pelo Segura DSM. A senha nunca é impressa: o log mostra só uma
  impressão digital curta (6 caracteres do SHA-256), que muda após a rotação.

  Variáveis: DB_HOST, DB_USER, DB_PASSWORD (do DSM); DB_NAME (padrão AppPedidos);
             DB_SERVER opcional: sobrescreve o servidor (ex.: localhost\SQLEXPRESS).
#>
$ErrorActionPreference = 'Stop'

foreach ($n in 'DB_USER', 'DB_PASSWORD') {
  if ([string]::IsNullOrEmpty([Environment]::GetEnvironmentVariable($n))) { throw "$n não veio do DSM" }
}
$server = $env:DB_SERVER
if ([string]::IsNullOrWhiteSpace($server)) { $server = $env:DB_HOST }
if ([string]::IsNullOrWhiteSpace($server)) { throw 'DB_HOST não veio do DSM (ou defina DB_SERVER)' }
if ($env:DB_PORT -and $server -notmatch '[\\,]') { $server = "$server,$env:DB_PORT" }
$database = $env:DB_NAME
if ([string]::IsNullOrWhiteSpace($database)) { $database = 'AppPedidos' }

$sha = [Security.Cryptography.SHA256]::Create()
$fp = (($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($env:DB_PASSWORD)) | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 6)

Write-Host "[deploy] Pipeline: $env:JOB_NAME #$env:BUILD_NUMBER"
Write-Host "[deploy] SQL Server: $server | banco: $database | login: $env:DB_USER"
Write-Host "[deploy] Senha recebida do DSM: ******** ($($env:DB_PASSWORD.Length) caracteres, nunca impressa)"
Write-Host "[deploy] Impressão digital da senha: $fp  (muda quando a senha é rotacionada)"

$csb = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
$csb['Data Source'] = $server
$csb['Initial Catalog'] = $database
$csb['User ID'] = $env:DB_USER
$csb['Password'] = $env:DB_PASSWORD
$csb['Encrypt'] = $true
$csb['TrustServerCertificate'] = $true   # laboratório: certificado autoassinado do SQL Server
$csb['Connect Timeout'] = 10
$csb['Application Name'] = 'Jenkins - Segura DSM demo'

$cn = New-Object System.Data.SqlClient.SqlConnection $csb.ConnectionString
try {
  $cn.Open()
} catch {
  throw "Falha ao conectar no SQL Server como $($env:DB_USER): $($_.Exception.InnerException.Message) $($_.Exception.Message)"
}
try {
  $ins = $cn.CreateCommand()
  $ins.CommandText = 'INSERT INTO dbo.Deploys (Job, Build) VALUES (@job, @build)'
  [void]$ins.Parameters.AddWithValue('@job', [string]$env:JOB_NAME)
  [void]$ins.Parameters.AddWithValue('@build', [int]("0$env:BUILD_NUMBER"))
  [void]$ins.ExecuteNonQuery()

  $q = $cn.CreateCommand()
  $q.CommandText = 'SELECT TOP 5 Id, Job, Build, DeployedBy, FORMAT(DeployedAt, ''dd/MM HH:mm:ss'') AS Quando FROM dbo.Deploys ORDER BY Id DESC'
  $table = New-Object System.Data.DataTable
  $table.Load($q.ExecuteReader())
  Write-Host '[deploy] Últimos deploys registrados no SQL Server:'
  $table | Format-Table -AutoSize | Out-String -Width 200 | Write-Host
} finally { $cn.Close() }

Write-Host '[deploy] OK: deploy concluído sem nenhuma senha no Jenkins.'
