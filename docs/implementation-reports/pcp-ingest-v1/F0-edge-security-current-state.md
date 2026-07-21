# F0 — Estado atual de Edge Functions / Storage / Bucket (read-only)

Inspeção somente leitura. Nenhuma configuração foi alterada.

## 1. `supabase/config.toml`

Conteúdo atual completo:

```
project_id = "fipyeknmajdkihuowrpk"
```

- Nenhum bloco `[functions.*]`.
- Nenhum `verify_jwt` explícito para função alguma.
- Nenhum `import_map` configurado.

## 2. Diretório `supabase/functions/`

Não existe no repositório. Listagem retorna vazio:

```
$ ls supabase/functions/
(empty)
```

Nenhuma Edge Function está definida no repositório-fonte. Se houver
funções deployadas historicamente, elas não são gerenciadas por este
projeto (fora do escopo desta auditoria; F0 não deploy-a nem inspeciona
runtime remoto).

## 3. Comportamento de `verify_jwt` — correção

Registro corrigido (retifica versão anterior desta seção):

- **O padrão da plataforma Supabase é `verify_jwt = true`.** Fonte:
  documentação oficial Supabase Edge Functions — "JWT verification"
  (`supabase.com/docs/guides/functions/auth`), que declara "By default,
  Edge Functions require a valid JWT in the authorization header".
- Sem declaração explícita em `[functions.<name>]`, o comportamento
  esperado é exigir JWT válido do Supabase Auth no header `Authorization`.
- A diretiva interna `cloud-edge-config` afirma que "most Lovable-managed
  edge functions already deploy with `verify_jwt = false`" — isso descreve
  o comportamento de funções **atualmente gerenciadas** pela plataforma
  Lovable Cloud (que já as declara individualmente), **não** um default
  automático para novas funções. A versão anterior deste documento
  interpretou incorretamente aquela nota como default global — está
  retificada aqui.

## 4. Autenticação prevista para `ingest-pcp` (a formalizar em F3)

`ingest-pcp` é uma função **externa autenticada por HMAC**. O robô
GitHub Actions **não** possui sessão Supabase — portanto o modelo de JWT
padrão não se aplica. Em F3 (não autorizada agora), o `config.toml`
receberá a declaração explícita:

```toml
project_id = "<preservado>"

[functions.ingest-pcp]
verify_jwt = false
```

**Importante — não é "função sem autenticação":** `verify_jwt = false`
apenas desliga a checagem de JWT do Supabase Auth feita **antes** do
handler. A autenticação obrigatória continua, transferida para dentro do
handler:

1. O handler deve **primeiro** validar `x-ingest-timestamp` (janela ≤ 5
   min, tolerância anti-replay).
2. **Somente depois** validar `x-ingest-signature` = HMAC-SHA256 de
   `timestamp + "." + rawBody` com o secret compartilhado, em comparação
   de tempo constante.
3. Só então parsear e processar o corpo.
4. Qualquer falha em (1) ou (2) devolve `401` sem tocar em Storage, DB
   ou pipeline.

Esse contrato é o que a fatia F3 formalizará; F0 apenas registra o
requisito e a fonte técnica. Nenhuma configuração foi aplicada.



## 5. Estado atual do bucket `relatorios` — escopo da consulta

**Ambiente consultado:** banco remoto vinculado ao projeto GDT no
Lovable Cloud (Supabase gerenciado). URL, chaves e secrets **não** são
reproduzidos aqui.

**Mecanismo de consulta:** ferramenta `supabase--read_query` da própria
plataforma Lovable, que executa SQL somente-leitura contra o banco
remoto vinculado do projeto atual (não é `supabase local`, não é preview
isolado, não é ambiente de terceiros). A conexão remota estava efetiva
no momento da consulta — outras leituras da mesma sessão de auditoria
(por exemplo, catálogo de `import_batches`) retornaram dados
consistentes, comprovando que a ausência não decorre de conexão inativa.

**Consulta 1 — bucket alvo:**

```sql
SELECT id, name, public, file_size_limit, allowed_mime_types, created_at
FROM storage.buckets WHERE id = 'relatorios';
```

Resultado: 0 linhas.

**Consulta 2 — enumeração ampla:**

```sql
SELECT id, name, public FROM storage.buckets ORDER BY id;
```

Resultado: 0 linhas.

**Interpretação — o que a evidência prova e o que NÃO prova:**

Prova:
- No projeto Supabase vinculado ao GDT via Lovable Cloud, hoje, **não
  existe** um bucket com `id='relatorios'`, nem nenhum outro bucket
  registrado em `storage.buckets`.

Não prova (retificação da versão anterior):
- **Não prova** que o robô publica em um projeto Supabase diferente. A
  ausência é consistente com múltiplas hipóteses ainda em aberto:
  (i) o robô publica em outro projeto Supabase (workspace distinto);
  (ii) o bucket existe neste mesmo projeto mas foi provisionado por um
  mecanismo que não populou `storage.buckets` (extremamente
  improvável, mas não descartável);
  (iii) o nome real do bucket difere de `relatorios`;
  (iv) o bucket foi removido entre a validação externa citada no plano
  v2 e o momento desta consulta.

**Ação requerida antes de F1:** reconciliar com o operador do robô qual
é o projeto/URL/bucket exato de publicação. Enquanto essa reconciliação
não estiver formalizada por evidência (screenshot do painel + `SELECT`
no projeto correto), **F1 não pode ser autorizada** — a Edge Function
não tem alvo determinístico para leitura.

**F0 apenas registra a discrepância.** Nenhuma criação, alteração ou
tentativa de acesso ao bucket foi feita.



## 6. Referências a URL pública no código

```bash
$ rg -n "getPublicUrl|relatorios/pcp|dados_pcp" src/
(nenhum resultado)
```

Nenhum consumidor no cliente lê o bucket `relatorios` diretamente. Não
há dependência atual do estado público do bucket dentro do app GDT.

## 7. Notas para F1+ / F7

Correções obrigatórias antes de qualquer trabalho de download:

- Confirmar o projeto Supabase de destino (bucket pode estar em outro
  projeto do workspace, ou o nome real difere de `relatorios`).
- Confirmar o caminho interno real (`pcp/YYYY-MM-DD/arquivo.xlsx` foi
  informado pelo responsável — precisa ser verificado com um
  `storage.objects` filtrado pelo bucket correto).
- Somente depois disso F7 poderá tornar o bucket privado e F3 poderá
  configurar o download via service_role.
