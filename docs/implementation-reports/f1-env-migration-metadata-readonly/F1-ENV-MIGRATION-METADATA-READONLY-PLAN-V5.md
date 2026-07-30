# F1 ENV — diagnóstico read-only da metadata de migrations — Plano Técnico v5

## Estado e escopo

Este canal manual é dedicado exclusivamente à inspeção estrutural da metadata de migrations em homologação. Ele não reutiliza nem parametriza a remediação ACL R9, não aceita SQL, URI, caminho ou comando por input e não executa migrations, Supabase CLI, `supabase db push` ou comparação estrutural ampla.

O SQL e o wrapper congelados são:

- SQL SHA-256 canônico LF: `1db818ec9b58ff92683d9be4401ea0b71868fbefb7c64e937a27dd1afb49d880`;
- wrapper SHA-256 canônico LF: `b8183350f6ed48777e3c23e4ac38ef5d32a88a53a67eedd6f352c80e660e7d89`.

O hash deste relatório não aparece nele próprio; é congelado somente no sidecar e no workflow.

## Arquitetura

O workflow manual valida repositório, ator, evento, `refs/heads/main` e três confirmações textuais. O checkout usa o commit imutável `${{ github.sha }}` e confirma `git rev-parse HEAD = GITHUB_SHA`. As permissões são `contents: read`, a concorrência é exclusiva sem cancelamento automático e o timeout fixo é de dez minutos.

O workflow usa exclusivamente `secrets.HOMOLOG_DATABASE_URL`, instala o cliente PostgreSQL e copia o binário versionado real para `/usr/local/bin/psql` como `root:root` modo `0755`. Somente o wrapper dedicado é executado. Nenhum artifact é publicado: apenas a saída aprovada e sanitizada aparece no log.

## SQL fixo

O script usa bytes Git canônicos UTF-8/LF, rejeita CR, começa com `BEGIN TRANSACTION READ ONLY;`, contém sete `SELECT` e termina com `ROLLBACK;`. Não contém DDL, DML, `LOCK`, `GRANT`, `REVOKE`, funções persistentes, tabelas temporárias ou metacomandos e substituições do psql. A única variável passada ao psql é `ON_ERROR_STOP=1`.

A primeira consulta produz exatamente `READ_ONLY_CHECK|t` quando o PostgreSQL confirma o modo efetivo read-only. Q1–Q4 retornam somente os resultados estruturais aprovados. Q5 e Q6 excluem `pg_catalog`, `information_schema`, `pg_toast*`, `pg_temp_*` e `pg_toast_temp_*`; apresentam apenas agregações anônimas. Q6 não usa `format_type` e expõe somente código de relkind, categoria genérica fixa e contagem.

Após o marcador, cada linha do SQL é uma única coluna JSON construída por `pg_catalog.jsonb_build_object(...)::text`, com `record_type` pertencente ao conjunto fechado Q1–Q6. Nenhum valor da coluna `version` é lido.

## Controles contra escrita e produção

`PGOPTIONS` é exatamente `-c default_transaction_read_only=on`, aplicado antes da conexão; o SQL abre explicitamente `BEGIN TRANSACTION READ ONLY`; e a primeira consulta comprova o estado efetivo. O psql usa exatamente `-X --no-psqlrc -qAt -F '|' -v ON_ERROR_STOP=1 -f <SQL_FIXO>`. Nos argumentos do psql são proibidos `-c`, `--command`, SQL via stdin, heredoc e argumentos adicionais.

O wrapper aplica os mesmos 14 gates estruturais de URI da R9, exige o projeto de homologação `fqqffqfsqjxiklizuqto` e rejeita em toda a URI a referência produtiva `fipyeknmajdkihuowrpk`. `PGCONNECT_TIMEOUT=15` é fixo. Timeout ou falha de conexão não autorizam repetição automática.

O `ROLLBACK` explícito pode não ser alcançado quando `ON_ERROR_STOP` encerra o psql após erro. Mesmo nesse caso, `default_transaction_read_only=on`, a transação explicitamente read-only e o encerramento da sessão impedem persistência; não se afirma rollback explícito sem evidência.

## Credenciais e PGPASSFILE

A URI é analisada sem ser colocada em argv. A senha é percent-decoded estritamente antes do escape `.pgpass`. Componentes obrigatórios vazios ou contendo NUL, CR ou LF são recusados. Cada `\` vira `\\` e cada `:` vira `\:`. O arquivo contém exatamente uma entrada e exatamente uma LF final, é regular, não symlink, pertence ao processo e usa modo `0600` dentro de diretório `0700`.

Após criar os descritores protegidos, `HOMOLOG_DATABASE_URL` é removida. Um launcher interno sob `env -i` lê o descritor `0600` e usa `execve`; host, usuário, senha e URI não aparecem nos argumentos do processo filho. O ambiente mínimo contém apenas HOME, locale, PATH e as variáveis libpq aprovadas.

## Saída fail-closed

Stdout e stderr são capturados em arquivos temporários `0600`. Antes de qualquer apresentação, o wrapper exige uma única ocorrência de `READ_ONLY_CHECK|t` como primeira linha útil. Marcador ausente, falso, duplicado, fora da primeira posição ou saída vazia bloqueia toda a saída.

Todas as linhas posteriores devem ser JSON válido e ter `record_type` aprovado. NUL, ESC, sequências ANSI, CR, controles C0 não permitidos, DEL, UTF-8 inválido, JSON inválido ou tipo inesperado bloqueiam toda a saída. A sanitização substitui literalmente URI, senha, usuário e host; o scanner residual usa padrões constantes e falha de modo fechado. Nenhum valor sensível aparece em argv nem nas mensagens de erro do sanitizador.

## Códigos de saída

Códigos internos `2–19` são reservados a pré-condições; `15` identifica PGPASSFILE inválido; `94` identifica confirmação read-only ausente, falsa, duplicada ou mal posicionada; `95` identifica saída/JSON/controle/sanitização inválida. Falhas de segurança têm precedência e bloqueiam a saída.

O código do psql nunca é devolvido diretamente: `0 → 0` somente após todas as validações; `1 → 21`; `2 → 22`; `3 → 23`; demais não zero `→ 24`; `130 → 25`; `143 → 26`. O `psql_rc` original aparece somente no registro sanitizado `PSQL_STATUS`.

## Validação estática e sintética

Sem alegar parse completo do PostgreSQL, a revisão exige validação estrutural estática, contagem e ordem dos comandos, delimitadores, buscas negativas, revisão byte a byte, LF canônico e hashes independentes. Os testes sintéticos cobrem marcador válido, ausente, falso, duplicado, fora da primeira linha, saída vazia e `psql_rc` não zero; JSON válido e inválido; record types; NUL, ESC, ANSI e controles; e PGPASSFILE com senha simples, dois-pontos, barra invertida, ambos, percent-encoding válido, CR/LF/NUL, exatamente uma linha e ausência em log/argv.

## Critérios operacionais

A coleta só é válida se todos os hashes, gates, permissões, argumentos fixos, marcador read-only, JSON, sanitização e scanner residual forem aprovados. Candidatos anônimos encontrados por Q5/Q6 exigem uma segunda coleta separada e nova autorização para revelar nomes. A execução deve ser única e explicitamente autorizada; não há retry automático.
