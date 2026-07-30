# F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R9 — RELATÓRIO

> **Natureza:** documentação, preparação técnica e registro auditável das tentativas em homologação.
> **Artefatos produzidos:**
> `docs/implementation-reports/f1-env-acl/acl-remediation-r9.sql`
> `docs/implementation-reports/f1-env-acl/run-acl-remediation-r9.sh`
> `docs/implementation-reports/f1-env-acl/F1-ENV-1-4B-ACL-REMEDIATION-PLAN-R9.sha256`
>
> **Histórico operacional:** houve três tentativas em homologação. As duas primeiras
> abortaram antes de qualquer processo filho, conexão ou SQL. Na terceira, o `psql`
> iniciou, conectou em homologação e iniciou o SQL, que falhou no gate PRE-LOCK com
> `rc=3`, antes de qualquer `LOCK` ou `REVOKE`; a transação única efetuou rollback.
> Não houve acesso à produção, migration 38+ ou execução de F1. Uma nova execução
> real exige autorização operacional explícita.

---

## 1. Changelog R8 → R9

| # | Bloqueador R8 | Correção na R9 |
|---|---|---|
| 1 | `HOMOLOG_DATABASE_URL` permanecia herdável pelo processo filho | A variável é exportada apenas para o parser, usada para gerar o `PGPASSFILE`, depois removida com `unset HOMOLOG_DATABASE_URL`. Um gate confirma sua ausência antes de qualquer filho. O filho nasce por `env -i`. |
| 2 | `PSQL_BIN` permitia desviar o entrypoint real | `PSQL_BIN` e mock externo são proibidos em todos os modos. O modo real resolve `psql` internamente em `PATH` controlado, exige tipo `file`, caminho absoluto resolvido, arquivo regular/executável e não gravável por grupo/outros. |
| 3 | Testes e execução real compartilhavam o mecanismo de substituição do binário | Foram definidos três modos mutuamente controlados: documental, teste e real. O teste usa um mock **interno e fixo**, criado pelo próprio wrapper, sem operações de rede; o modo real não aceita qualquer mock. |
| 4 | `clean()` rejeitava C0/DEL, mas não controles Unicode C1 nem separadores de linha/parágrafo | O parser importa `unicodedata` e rejeita categorias `Cc`, `Zl` e `Zp` após percent-decoding, incluindo `U+0085`, `U+2028` e `U+2029`. |
| 5 | Ambiente mínimo era apenas declarativo | O processo filho é iniciado por `env -i`, recebendo somente `HOME` temporário, `LC_ALL`, `PATH` controlado e os seis parâmetros libpq aprovados: `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSFILE`, `PGSSLMODE`. |
| 6 | Tratamento de sinais dependia de filho em background | O filho permanece em primeiro plano e no mesmo process group. SIGINT/SIGTERM de terminal atingem o filho diretamente; traps do wrapper garantem cleanup e códigos 130/143. |
| 7 | Compatibilidade de tipos internos do PostgreSQL | A lógica de ACL foi preservada. Foram adicionados somente sete casts explícitos `::text` nas serializações de campos internos `"char"`, sem alterar comparações, gates, `LOCK`, `REVOKE` ou ordem de execução. |

---

## 2. Modos do wrapper

### 2.1 Modo documental — padrão

Sem `ACL_R9_EXECUTE=1` e sem `ACL_R9_TEST_MODE=1`, o wrapper:

1. valida arquivo, hash, permissões, URI e projeto;
2. cria e valida o `PGPASSFILE` temporário;
3. remove `HOMOLOG_DATABASE_URL` do ambiente;
4. não cria processo filho;
5. executa cleanup e encerra com código 0.

### 2.2 Modo de teste — `ACL_R9_TEST_MODE=1`

- É incompatível com `ACL_R9_EXECUTE=1`.
- Não aceita caminho de mock fornecido externamente.
- Cria um mock interno fixo no diretório temporário.
- O mock não contém operação de rede.
- Verifica que `HOMOLOG_DATABASE_URL` não existe no ambiente do filho.
- Rejeita qualquer variável `PG*` diferente das seis autorizadas.
- Verifica que o `PGPASSFILE` é regular, não symlink e possui permissão 0600.
- Permite apenas controles sintéticos de resultado, espera e conferência do sufixo do `PGPASSFILE`.

### 2.3 Modo real — `ACL_R9_EXECUTE=1`

Cada execução real exige autorização operacional explícita. Nesse modo:

- `PSQL_BIN` externo causa abort antes de qualquer conexão;
- `PATH` é substituído por uma lista controlada;
- `psql` deve ser resolvido como arquivo real;
- o caminho é canonicalizado;
- o binário deve ser regular, executável e não gravável por grupo/outros;
- a invocação permanece:

```bash
psql -X --no-psqlrc \
  -v ON_ERROR_STOP=1 --single-transaction \
  -f <SCRIPT_DIR>/acl-remediation-r9.sql
```

A URI e a senha não aparecem nos argumentos.

---

## 3. Parser estrutural e percent-decoding

O parser usa Python 3:

```python
from urllib.parse import urlsplit, unquote
```

`unquote_plus` não é utilizado; portanto, `+` permanece `+`.

### 3.1 Gates

1. URI bruta sem aspas ou whitespace;
2. nenhum placeholder;
3. percent-encoding sintaticamente válido;
4. URI decomponível por `urlsplit`;
5. scheme exatamente `postgresql`;
6. username bruto e decodificado exatamente `postgres.fqqffqfsqjxiklizuqto`;
7. password presente e não vazia;
8. hostname no padrão estrito `aws-[a-z0-9-]+.pooler.supabase.com`;
9. exatamente um host, um `@`, sem vírgulas, sem IPv6 ambíguo e sem percent-encoding no host;
10. porta exatamente `5432`;
11. path exatamente `/postgres`, query vazia e fragment vazio;
12. referência produtiva ausente em toda a URI;
13. projeto ancorado no username;
14. username, password e hostname decodificados sem categorias Unicode `Cc`, `Zl` ou `Zp`.

### 3.2 Controles pós-decoding

São rejeitados, entre outros:

- NUL, CR, LF e TAB;
- controles ASCII C0 e DEL;
- controles C1, incluindo `U+0085`;
- separador de linha `U+2028`;
- separador de parágrafo `U+2029`.

---

## 4. PGPASSFILE e ambiente do filho

O parser grava diretamente o `PGPASSFILE` 0600 no formato:

```text
hostname:port:database:username:password
```

Escapes libpq:

- `\` → `\\`;
- `:` → `\:`.

A senha decodificada nunca retorna ao shell. Depois da validação do arquivo:

```bash
unset HOMOLOG_DATABASE_URL
```

O filho é criado com `env -i`. Os únicos parâmetros libpq presentes são:

- `PGHOST`;
- `PGPORT=5432`;
- `PGDATABASE=postgres`;
- `PGUSER=postgres.fqqffqfsqjxiklizuqto`;
- `PGPASSFILE=<arquivo temporário 0600>`;
- `PGSSLMODE=require`.

`HOME` aponta para o diretório temporário, evitando leitura de configurações e credenciais do usuário. `-X` e `--no-psqlrc` continuam obrigatórios.

---

## 5. Cleanup e sinais

- `trap cleanup EXIT` permanece ativo até o encerramento controlado.
- Modo documental limpa antes de sair.
- Modo de teste e modo real executam o filho em primeiro plano.
- O código de saída do filho é preservado.
- SIGINT e SIGTERM enviados ao process group resultam em 130 e 143.
- O diretório temporário e o `PGPASSFILE` foram verificados como removidos após sucesso, falha, SIGINT e SIGTERM.

---

## 6. Preservação da lógica de ACL e compatibilidade de tipos

A lógica de ACL da R9 foi preservada. A correção posterior à terceira tentativa adiciona somente sete casts explícitos `::text` para eliminar ambiguidades do operador de concatenação com campos internos `"char"` do PostgreSQL: `typtype`, dois usos de `relkind`, `attidentity`, `attgenerated`, `prokind` e `provolatile`.

Não foram alterados comparações, gates, `LOCK`, `REVOKE`, migrations, ordem de execução ou regras de ACL. Como os sete casts alteram bytes do arquivo, o SQL corrigido não é byte a byte idêntico à versão anterior.

Permanecem preservados:

- gates F1 em `pg_class`, `pg_proc`, `pg_type` e `pg_enum`;
- inventário bidirecional `relkind IN ('r','p')`;
- `relkind='r'` congelado para as 11 tabelas;
- owner, RLS, FORCE RLS, ACL do owner e `attacl` no escopo normativo;
- estado sintético completo;
- zero linhas nas dez tabelas operacionais;
- migrations 1–37 exatas;
- SOURCE total 215: 44 anon + 83 authenticated + 88 service_role;
- TARGET total 131: 0 anon + 43 authenticated + 88 service_role;
- `raw_attendances` com `ALL` de `authenticated` preservado;
- `service_role` intocado;
- zero `GRANT`;
- DEFAULT ACL do schema `public` e global;
- remediação somente quando `pre_state='SOURCE'`;
- gates PRE-LOCK, POS-LOCK e POST;
- timeouts fail-fast;
- fingerprints comparados por nomes e valores.

---

## 7. Validação local anterior T1–T21

Todos esses testes locais anteriores usaram URIs sintéticas. Nenhum deles chamou `psql` real ou abriu conexão; essa afirmação se limita à bateria T1–T21 e não às tentativas reais registradas na seção 8.

| Teste | Cenário | Resultado |
|---|---|---|
| T1 | URI sintética correta, modo documental | 14/14; nenhum filho |
| T2 | username errado, ref correto apenas na senha | abort 2 |
| T3 | senha com `+` | `+` preservado |
| T4 | senha com `%3A` | `\:` no PGPASSFILE |
| T5 | senha com `%5C` | `\\` no PGPASSFILE |
| T6 | `%0A` | abort 2 |
| T7 | `%0D` | abort 2 |
| T8 | `%00` | abort 2 |
| T9 | `%ZZ` | abort 2 |
| T10 | SQL com um byte adicional | abort 4 por SHA divergente |
| T11 | mock interno com rc 0 | rc 0 e cleanup |
| T12 | mock interno com rc 42 | rc 42 preservado e cleanup |
| T13 | SIGINT / SIGTERM no process group | rc 130 / 143 e cleanup |
| T14 | qualquer modo documental | nenhum processo filho |
| T15 | mock prova ausência de `HOMOLOG_DATABASE_URL` | aprovado |
| T16 | `PSQL_BIN` definido | abort 9 |
| T17 | mock interno em modo de teste | aprovado |
| T18 | teste e execução real simultâneos | abort 9 |
| T19 | `%C2%85` → U+0085 | abort 2 |
| T20 | `%E2%80%A8` → U+2028 | abort 2 |
| T21 | `%E2%80%A9` → U+2029 | abort 2 |

Além dos 21 cenários, foram feitas asserções separadas de cleanup, mensagens e códigos: **27/27 verificações aprovadas**.

---

## 8. Histórico das tentativas reais em homologação

1. **Primeira tentativa:** abortada nos gates estruturais da URI, sem criação de processo filho, conexão ou execução de SQL.
2. **Segunda tentativa:** abortada porque o `psql` canônico apresentou permissão `777`, sem criação de processo filho, conexão ou execução de SQL.
3. **Terceira tentativa:** `psql` iniciado, conexão estabelecida em homologação e SQL iniciado. A execução falhou em `pg_temp.f_gate_relkind(text)`, chamado por `f_gates_critical('PRE-LOCK')`, com `rc=3`, antes do primeiro `LOCK` e de qualquer `REVOKE`. A opção `--single-transaction` garantiu rollback da transação.

Não deve haver nova execução sem autorização operacional específica.

---

## 9. SHA-256

| Artefato | SHA-256 |
|---|---|
| `acl-remediation-r9.sql` | `e06fd1378d150d34067fc4d365bdff9f083e3698ebf2976940824e58f9a26f4c` |
| `run-acl-remediation-r9.sh` | `2f90128a94f3607fdaeae7f3d3d2aae3770a7f811dcb84cae73852d5682848a0` |
| relatório R9 | registrado no sidecar após a finalização deste documento |

A autoverificação do wrapper cobre somente o SQL. Os hashes do SQL **e do wrapper** são congelados externamente no sidecar e no workflow e devem ser conferidos antes de qualquer autorização real.

---

## 10. Estado final

- SQL: **iniciado na terceira tentativa e interrompido no PRE-LOCK**;
- `psql` real: **iniciado na terceira tentativa**;
- conexões: **uma conexão em homologação na terceira tentativa**;
- resultado transacional: **rollback por `--single-transaction`, antes de `LOCK` e `REVOKE`**;
- acesso à produção: **zero**;
- migration 38+: **zero**;
- F1 / F1-EXEC.1: **zero**;
- wrapper: **três tentativas reais registradas na seção 8**;
- lógica de ACL: **preservada; somente sete casts explícitos `::text` adicionados**;
- migration 37: **aplicada em homologação e não congelada**.

**F1-ENV.1.4B-ACL-REMEDIATION-PLAN-R9 — PREPARADO PARA AUDITORIA DOCUMENTAL.**
