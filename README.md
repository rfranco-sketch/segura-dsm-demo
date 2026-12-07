# Demo Segura DSM + GitHub Actions

O GitHub Actions faz o deploy de uma aplicação de exemplo no SQL Server e recebe a senha do banco do **Segura DSM** na hora da execução. Nenhuma senha fica no repositório, nos secrets do GitHub ou no log.

```
GitHub (repositório + Actions)
   │ dispara o workflow
   ▼
Runner self-hosted (Windows Server 2025) ── OAuth 2.0 ──▶ Segura DSM (rfranco.br.segura.global)
   │  dsm.exe runb → DB_HOST, DB_USER, DB_PASSWORD
   ▼
SQL Server local ── banco AppPedidos, login demo_app
```

O GitHub guarda só a credencial OAuth 2.0 da aplicação A2A, como secret do repositório.

## Conteúdo

| Caminho | Função |
|---|---|
| `.github/workflows/00-antes-segredo-no-codigo.yml` | **Antes**: senha no YAML e exposta no log |
| `.github/workflows/01-depois-com-segura-dsm.yml` | **Depois**: segredos via Segura DSM (modos `cli`, `api` ou `mock`) |
| `scripts/dsm-run.ps1` | Busca os segredos, injeta, mascara no log (`::add-mask::`) e limpa os arquivos |
| `scripts/demo-deploy.ps1` | Conecta no SQL Server com o login vindo do Segura e grava em `dbo.Deploys` |
| `sql/setup-sqlserver.ps1` | Cria banco, login e tabela (já executado no seu servidor) |
| `sql/rotate-sql-password.ps1` | Troca manual da senha, para a demo de rotação |

## Passo a passo

### 1. Criar o repositório
Crie um repositório **privado** no GitHub (ex.: `segura-dsm-demo`) e envie estes arquivos:

```powershell
cd C:\caminho\dsm-github-demo
git init -b main
git add .
git commit -m "Demo Segura DSM + GitHub Actions"
git remote add origin https://github.com/SEU-USUARIO/segura-dsm-demo.git
git push -u origin main
```

Sem git no servidor? Use **Add file › Upload files** no GitHub. A pasta `.github` precisa subir junto, com a mesma estrutura.

### 2. Instalar o runner self-hosted no Windows Server
No repositório: **Settings › Actions › Runners › New self-hosted runner › Windows x64**. Siga os comandos da página num PowerShell **como Administrador**, dentro de uma pasta como `C:\actions-runner`.

- Rótulos: mantenha os padrões (`self-hosted`, `Windows`, `X64`).
- Quando perguntar *"run as service?"*, responda **Y**. O runner fica ativo mesmo depois de deslogar.
- Confira que ele aparece como **Idle** (verde) na página de Runners.

O runner usa o `dsm.exe` que já está em `C:\segura\dsm-demo\bin\dsm.exe` e conecta no SQL Server local.

### 3. Secrets e variáveis do repositório
**Settings › Secrets and variables › Actions**

Aba **Secrets** (criptografados, mascarados no log):

| Nome | Valor |
|---|---|
| `SEGURA_URL` | `https://rfranco.br.segura.global` (sem a barra no final) |
| `SEGURA_CLIENT_ID` | Client ID da aplicação A2A |
| `SEGURA_CLIENT_SECRET` | Client Secret da aplicação A2A |

Aba **Variables** (não são segredos):

| Nome | Valor |
|---|---|
| `DSM_APPLICATION` | `jenkins-demo` (ou o nome que você cadastrou no DSM) |
| `DSM_SYSTEM` | `app-pedidos` |
| `DSM_ENVIRONMENT` | `producao` |

### 4. Testar
**Actions › 01 - Depois (Segura DSM) › Run workflow**
1. Primeiro com `dsm_mode = mock`: valida o runner e o SQL Server sem acessar o Segura.
2. Depois com `dsm_mode = cli`: busca os segredos de verdade no seu tenant.

O resultado esperado no log:
```
[dsm-run] Segredos injetados pelo DSM: DB_HOST,DB_NAME,DB_PASSWORD,DB_USER
[dsm-run] Valores sensíveis registrados como máscara no GitHub Actions (::add-mask::)
[deploy] Senha recebida do DSM: ******** (11 caracteres, nunca impressa)
[deploy] Impressão digital da senha: xxxxxx
[deploy] Últimos deploys registrados no SQL Server: ...
```

## Roteiro da demo (~10 min)
1. **`00`, a dor**: abra o YAML no GitHub e mostre a senha versionada no repositório (e no histórico de commits). Rode e mostre a senha em texto claro no log.
2. **`01`, a solução**: o YAML não tem segredo. O log mostra só os nomes, a senha mascarada e o insert no SQL Server. Mostre também o **Summary** do run.
3. **Push = deploy**: altere qualquer arquivo em `scripts/` e faça commit. O `01` dispara sozinho.
4. **Rotação**: troque a senha pelo Segura (ou com `sql\rotate-sql-password.ps1` + atualização no Segura). Rode o `01`: a impressão digital muda e funciona. Rode o `00`: falha no login.
5. **Auditoria**: mostre no Segura o registro de acesso da aplicação A2A.

## Observações
- **`--tool`**: o workflow usa `linux` por padrão, que só gera o `.runb.vars`. A opção `github` existe na CLI, mas o comportamento dela não está documentado. Teste antes de usar numa demo com cliente.
- **Segurança do runner self-hosted**: use em repositório **privado**. Em repositório público, um fork poderia executar código no seu servidor.
- **Conta do serviço do runner**: por padrão é `NETWORK SERVICE`. Ela já tem leitura em `C:\segura\dsm-demo` e conecta no SQL com o login `demo_app`, então não precisa mudar nada.

## Troubleshooting

| Sintoma | O que verificar |
|---|---|
| Job fica em *"Waiting for a runner"* | Runner offline ou sem os rótulos `self-hosted` e `windows` |
| `Variável DSM_APPLICATION não definida` | Faltou criar as **Variables** do passo 3 |
| `Variável SENHASEGURA_URL não definida` | Faltou criar os **Secrets** do passo 3 |
| `DSM CLI não encontrado` | `dsm.exe` fora de `C:\segura\dsm-demo\bin` |
| `.runb.vars vazio ou ausente` | Autorização A2A ou nomes de aplicação/sistema/ambiente diferentes do DSM |
| `Login failed for user 'demo_app'` | `DB_PASSWORD` no Segura diferente da senha no SQL Server |
| SQL "server was not found" | Rode com `db_server = .` (conexão local) ou habilite TCP/IP no SQL Server |
