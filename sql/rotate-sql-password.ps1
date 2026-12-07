<#
  Troca a senha do login demo_app manualmente. Use quando o Segura NÃO estiver
  fazendo a troca automática da credencial.
  Depois atualize a senha no Segura (DSM ou cofre) e rode o pipeline 01 de novo.

  powershell -ExecutionPolicy Bypass -File .\rotate-sql-password.ps1 -NewPassword 'NovaSenha#2027'
#>
param(
  [string]$Server = 'localhost',
  [Parameter(Mandatory = $true)][string]$NewPassword,
  [string]$Login = 'demo_app'
)
$ErrorActionPreference = 'Stop'
$cn = New-Object System.Data.SqlClient.SqlConnection "Server=$Server;Database=master;Integrated Security=True;Encrypt=True;TrustServerCertificate=True"
$cn.Open()
try {
  $cmd = $cn.CreateCommand()
  $cmd.CommandText = "ALTER LOGIN [$Login] WITH PASSWORD = N'$($NewPassword.Replace("'", "''"))'"
  $cmd.ExecuteNonQuery() | Out-Null
} finally { $cn.Close() }
Write-Host "Senha do login $Login alterada."
Write-Host '1) Atualize a senha no Segura.'
Write-Host '2) Rode 01-depois-com-segura-dsm: funciona sem mexer no Jenkins.'
Write-Host '3) Rode 00-antes-segredo-no-jenkinsfile: falha (senha velha no código).'
