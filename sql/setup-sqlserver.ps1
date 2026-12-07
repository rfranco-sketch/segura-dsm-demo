<#
.SYNOPSIS
  Prepara o SQL Server local para a demo: banco AppPedidos, login SQL demo_app e tabela de deploys.

.DESCRIPTION
  Rode como um usuário Windows que seja sysadmin no SQL Server (ex.: o Administrador que instalou).
  Usa autenticação Windows só para o setup; o pipeline usa o login SQL demo_app, cuja senha fica no Segura.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\setup-sqlserver.ps1 -Password 'DemoDb#2026'
  powershell -ExecutionPolicy Bypass -File .\setup-sqlserver.ps1 -Server 'localhost\SQLEXPRESS' -Password '...' -EnableMixedMode
#>
param(
  [string]$Server = 'localhost',
  [Parameter(Mandatory = $true)][string]$Password,
  [string]$Database = 'AppPedidos',
  [string]$Login = 'demo_app',
  [switch]$EnableMixedMode
)

$ErrorActionPreference = 'Stop'

function Invoke-Sql([string]$sql, [string]$db = 'master') {
  $cn = New-Object System.Data.SqlClient.SqlConnection "Server=$Server;Database=$db;Integrated Security=True;Encrypt=True;TrustServerCertificate=True;Connect Timeout=10"
  $cn.Open()
  try {
    $cmd = $cn.CreateCommand(); $cmd.CommandText = $sql
    return $cmd.ExecuteScalar()
  } finally { $cn.Close() }
}

Write-Host "Conectando em $Server com autenticação Windows..."
$version = Invoke-Sql "SELECT CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(50)) + ' ' + CAST(SERVERPROPERTY('Edition') AS nvarchar(100))"
Write-Host "SQL Server: $version"

# O pipeline usa login SQL, que exige o modo de autenticação misto.
$windowsOnly = [int](Invoke-Sql "SELECT CAST(SERVERPROPERTY('IsIntegratedSecurityOnly') AS int)")
if ($windowsOnly -eq 1) {
  if (-not $EnableMixedMode) {
    throw "O SQL Server está só com autenticação Windows. Rode de novo com -EnableMixedMode (reinicia o serviço do SQL Server) ou habilite 'SQL Server and Windows Authentication mode' no SSMS."
  }
  Write-Host 'Habilitando autenticação mista...'
  Invoke-Sql "EXEC xp_instance_regwrite N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'LoginMode', REG_DWORD, 2;" | Out-Null
  $instance = 'MSSQLSERVER'
  if ($Server -match '\\(.+)$') { $instance = $Matches[1] }
  $svcName = if ($instance -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$instance" }
  Write-Host "Reiniciando o serviço $svcName..."
  Restart-Service -Name $svcName -Force
  Start-Sleep -Seconds 5
}

$pwdSql = $Password.Replace("'", "''")

Invoke-Sql @"
IF DB_ID(N'$Database') IS NULL CREATE DATABASE [$Database];
IF SUSER_ID(N'$Login') IS NULL
  CREATE LOGIN [$Login] WITH PASSWORD = N'$pwdSql', DEFAULT_DATABASE = [$Database], CHECK_POLICY = ON, CHECK_EXPIRATION = OFF;
ELSE
  ALTER LOGIN [$Login] WITH PASSWORD = N'$pwdSql';
"@ | Out-Null

$sqlObjects = @"
IF USER_ID(N'$Login') IS NULL CREATE USER [$Login] FOR LOGIN [$Login];
IF OBJECT_ID(N'dbo.Deploys') IS NULL
  CREATE TABLE dbo.Deploys (
    Id         int IDENTITY(1,1) PRIMARY KEY,
    Job        nvarchar(200),
    Build      int,
    DeployedBy sysname   DEFAULT SUSER_SNAME(),
    DeployedAt datetime2 DEFAULT SYSDATETIME()
  );
GRANT SELECT, INSERT ON dbo.Deploys TO [$Login];
"@
Invoke-Sql $sqlObjects $Database | Out-Null

Write-Host ''
Write-Host "Pronto: banco [$Database], login SQL [$Login] e tabela dbo.Deploys."
Write-Host "Cadastre no Segura a credencial: servidor=$Server, usuário=$Login, senha=<a que você usou aqui>."
Write-Host 'Teste rápido no SSMS: conecte com autenticação SQL usando demo_app.'
