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

## 3. Comportamento padrão de `verify_jwt`

Segundo a documentação da Supabase e a integração Lovable Cloud usada
neste projeto (ver diretiva `cloud-edge-config` da plataforma):

- Sem bloco `[functions.<name>]`, o padrão do projeto no runtime Lovable
  Cloud é **`verify_jwt = false`** (Lovable-managed default).
- Isso significa que uma função criada sem bloco específico já
  aceitaria requisições sem JWT do Supabase Auth.
- **Para F0 este comportamento é apenas registrado; não é usado.**

## 4. Forma correta de desabilitar JWT exclusivamente para `ingest-pcp` (proposta a formalizar em F3)

Em F3 (não autorizada), o `config.toml` receberá:

```toml
project_id = "fipyeknmajdkihuowrpk"

[functions.ingest-pcp]
verify_jwt = false
```

Racional:
- `verify_jwt = false` é **necessário** para a Edge Function `ingest-pcp`
  porque o chamador (robô GitHub) NÃO possui sessão Supabase — a
  autenticação é feita por HMAC próprio da função (headers
  `x-ingest-timestamp` + `x-ingest-signature`).
- Nenhuma outra função precisa desse flag; o bloco fica isolado.
- A declaração explícita fica registrada mesmo que o default do projeto
  já seja `false`, para garantir contrato caso o default mude no futuro.

**Esta configuração não é aplicada em F0.** Fica registrada como
requisito de F3.

## 5. Estado atual do bucket `relatorios`

Consulta em `storage.buckets`:

```sql
SELECT id, name, public, file_size_limit, allowed_mime_types, created_at
FROM storage.buckets WHERE id='relatorios';
```

**Resultado: 0 linhas.** Nenhuma linha corresponde a `id='relatorios'`.

Consulta ampla:

```sql
SELECT id, name, public FROM storage.buckets ORDER BY id;
```

**Resultado: 0 linhas.**

Interpretação:
- Nenhum bucket está registrado na conta Supabase gerenciada por
  Lovable Cloud atualmente conectada.
- Ou o bucket `relatorios` **não foi criado neste projeto** (o robô
  externo pode estar publicando em outro projeto Supabase), **ou** o
  bucket foi provisionado por um caminho fora do catálogo padrão.
- Como esta descoberta contraria a premissa do plano ("bucket relatorios
  aparece atualmente como PUBLIC no painel"), F1+ precisa confirmar
  explicitamente com o responsável **em qual projeto Supabase o robô
  está publicando** antes de qualquer trabalho de download.
- Enquanto a discrepância não for esclarecida, a Edge Function
  `ingest-pcp` **não pode** baixar arquivos: não há bucket local para
  ler.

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
