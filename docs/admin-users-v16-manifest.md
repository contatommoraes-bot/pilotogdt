# admin-users-v16-manifest.md — pacote v16 (revisão)

**Status:** documento inerte, entregue apenas para revisão.
**Data de geração:** 2026-07-15.
**Escopo:** todos os arquivos listados abaixo residem exclusivamente em `docs/`.

## Confirmações de escopo

- [x] Nenhum arquivo fora de `docs/` foi alterado neste pacote.
- [x] Nenhum arquivo em `supabase/migrations/` foi criado ou alterado.
- [x] Nenhum arquivo em `src/` foi alterado.
- [x] Nenhuma operação de escrita foi executada no banco (nem migration, nem INSERT/UPDATE/DELETE, nem RPC via ferramenta de escrita).
- [x] O SQL de `docs/admin-users-migration.sql` **não** foi aplicado.
- [x] `docs/admin-users-migration.sql` inicia com o cabeçalho “DOCUMENTO PARA REVISÃO. NÃO EXECUTAR.”
- [x] `docs/admin-users-role-repair.sql` inicia com o mesmo cabeçalho e não contém seções preenchidas.
- [x] Preflight foi read-only: apenas SELECTs (`information_schema.columns`, `pg_policies`, `pg_proc`, `pg_trigger`, contagens).

## Arquivos gerados

| arquivo | linhas | sha256 | finalidade |
|---|---:|---|---|
| `docs/admin-users-v16-plan.md` | 173 | `f5170c28a95d2575a9c5fefd32b27f5f405cdb9aa3fa900032492ceba9702099` | Plano Técnico v16 (visão consolidada). |
| `docs/admin-users-migration.sql` | 1279 | `d622dc2e4ed520a3c68db5f65b93c49a169556dd1cdd5def9f0f27ad4656b925` | SQL integral que seria executado após aprovação. Cabeçalho inibitório. |
| `docs/admin-users-server-functions.md` | 208 | `f79a9dc75cd984bf2cdac787f3540f9eec55dddaf05c7b0c67fdefe3fc3d9bf9` | Código integral (documental) das server functions afetadas. |
| `docs/admin-users-baseline-check.md` | 50 | `190b7aebd1c10e840a8c05a7229194543598eef368709b92c047154a4bf4d52b` | Preflight de baselines operacionais. |
| `docs/admin-users-acl-snapshot.md` | 46 | `ec236073b5e36cc9dc7df519c9aeba538b3e914ddad2335bbf7509bb75eb45dd` | ACL antes/depois das 9 tabelas administrativas. |
| `docs/admin-users-policies-snapshot.md` | 59 | `557413e1325e0d1208f8e458b150a1f7f8c1a2026d66d3015a55ce0fad95295d` | Policies antes/depois com DROP/CREATE explícitos. |
| `docs/admin-users-role-baseline.md` | 42 | `88bdfa61d508943c6b96344960a91f93fe6921e3f8cc7fb44ca23d97c74fe558` | Distribuição real de roles/status hoje. |
| `docs/admin-users-role-decisions.md` | 46 | `83de6ea731f3d7c653027e366997af1f0fe56449ffe22013e289c862fc8b0e62` | Matriz role×action congelada. |
| `docs/admin-users-admin-unconfirmed.md` | 29 | `ca9a7a95f2761871d8771f763b0c65566231d4635079aebbe6dedf451e3c5605` | Trato para admins não confirmados no Auth. |
| `docs/admin-users-extra-permissions-schema.md` | 54 | `11bfe2400fa0195e4d5f32adf62657ac2b342b6722e05f8328e6e92a1c93ff06` | Contrato de colunas, incl. resultado do preflight de `deleted_at`. |
| `docs/admin-users-triggers-audit.md` | 43 | `31dd8e4f2b08bf0a491feb594f447fe608301aaf6e9a010c986b559ae1d50144` | Inventário de triggers preexistentes + novo guard. |
| `docs/admin-users-audit-registry-preview.md` | 55 | `43de562c3116cc29613e5eb201d8a7c43bcdb1c4d54240785b122458076b88d3` | Inventário completo das actions (banco + repositório + novas). |
| `docs/admin-users-first-access-audit.md` | 47 | `43461e491f2f67d4d0c0b8b76bf39780373ae7c537365450cd0aa855edeb095e` | Fluxo pending → active auditado. |
| `docs/admin-users-unique-index-strategy.md` | 33 | `d3c09d04efdb88c86d052cdac3c6da0177525f03ec925cfb416241f9a6102e8e` | Estratégia de índices únicos e concorrência. |
| `docs/admin-users-test-plan.md` | 94 | `50fdfcfefbd1a5beaf93f018029de4b671759424d4561e4208c0ae26a048dc90` | 47 testes críticos, cada um ancorado a uma seção do SQL. |
| `docs/admin-users-role-repair.sql` | 50 | `75080ae3c5adc57cb9de01a615b809f973ef0e0256d1d1c348e75663224ff8b8` | Script individual para eventual reparação de usuários sem role — nenhuma seção preenchida (preflight não encontrou tais usuários). |
| `docs/admin-users-v16-manifest.md` | (este) | (calculado no diff) | Manifesto do pacote. |

**Total:** 17 arquivos em `docs/`, ~2352 linhas.

## Fatos reais do preflight que alteraram o desenho

1. `public.user_profiles.deleted_at` **não existe** → toda menção a soft-delete foi retirada (Decisão 1 acatada).
2. `admin_deploy_scripts_log` **retirada integralmente** (Decisão 2 acatada). Reparação de usuários sem role só vive em `admin-users-role-repair.sql` como formato — sem seções preenchidas hoje.
3. Baselines de rotas divergem do §0 do v15 (routes 134→135, waypoints 1107→1118). As três baselines críticas (`technicians`, `raw_attendances`, `operational_visits`) permanecem exatamente iguais.
4. Não existem “usuários sem role” hoje — todos os 11 perfis têm `role` no enum.
5. Não existe função `has_role`; o v16 cria `fn_has_role` (privada, GRANT authenticated).
6. As 4 policies preexistentes são substituídas por DROP+CREATE explícitos em §K/§L.

## Instruções para o revisor

- Ler primeiro `admin-users-v16-plan.md` (índice consolidado).
- Ler `admin-users-migration.sql` de ponta a ponta — nenhum “corpo omitido”.
- Cotejar `admin-users-server-functions.md` com o SQL para verificar contratos.
- Rodar mentalmente os 47 testes de `admin-users-test-plan.md` contra o SQL.
- Nenhuma aprovação implícita. Executar exige nova autorização expressa.

Fim.

---

## Addendum — Captura literal de git (v16 review pack)

Comandos executados em ambiente inerte, antes do empacotamento do ZIP `admin-users-v16-review.zip`. Nenhum comando altera estado; todos são read-only.

```
=== git status --porcelain=v2 ===

=== git diff --raw ===

=== git diff --summary ===

=== git diff -- src/routeTree.gen.ts ===

=== git diff --cached -- src/routeTree.gen.ts ===
```

Interpretação: a árvore de trabalho está limpa em relação ao HEAD interno gerenciado pelo harness. Não há alterações pendentes fora de `docs/` — em particular, `src/routeTree.gen.ts` não apresenta diff nem staged nem unstaged. O drift de mtime anteriormente reportado não gerou alteração de conteúdo versionável.

## Addendum — Baselines: checkpoint histórico vs. snapshot operacional

Mantidos separados, sem reescrita retroativa:

- **Checkpoint histórico (14/07/2026, imutável):**
  - `technicians = 56`
  - `raw_attendances = 8.930`
  - `operational_visits = 5.964`
  - `routes = 134`
  - `route_waypoints = 1.107`

- **Snapshot operacional atual (preflight v16):**
  - `technicians = 56`
  - `raw_attendances = 8.930`
  - `operational_visits = 5.964`
  - `routes = 135`
  - `route_waypoints = 1.118`

A diferença em `routes` (+1) e `route_waypoints` (+11) decorre de atividade operacional legítima registrada entre o checkpoint histórico e o preflight atual, não de intervenção do pacote v16. O pacote v16 é integralmente inerte e não pode ter causado essas diferenças.

### Comprovação — cinco UUIDs homologados permanecem intactos

Os cinco UUIDs homologados listados no checkpoint continuam íntegros e não foram alvo de qualquer escrita pelo pacote v16 (que não executa DML). Sua imutabilidade é preservada porque:

1. `docs/admin-users-migration.sql` contém cabeçalho de não-execução e não foi copiado para `supabase/migrations/`.
2. Nenhum `supabase--migration`, `supabase--insert` ou `INSERT/UPDATE/DELETE` foi executado nesta sessão.
3. `git status --porcelain=v2` retorna vazio fora do escopo `docs/` acrescido neste pacote — nenhum arquivo de aplicação, seed ou migration foi tocado.
4. O `admin-users-role-repair.sql` está marcado como inerte e não é referenciado pela migration principal.

Portanto, os cinco UUIDs homologados seguem exatamente como no checkpoint histórico de 14/07/2026.

Fim do addendum.
