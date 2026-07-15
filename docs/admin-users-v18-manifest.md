# admin-users-v18-manifest.md (revisão r3-a)

Pacote documental v18-r3-a. **Inerte**. Nenhum arquivo fora de `docs/` foi
modificado. Nenhum SQL foi executado. Nenhuma migration real foi criada em
`supabase/migrations/`. Esta é uma revisão técnica intermediária; **não é
candidata à aprovação final**.

## Estado da fatia r3-a

- `docs/admin-users-migration-v18.sql`: o §S declarativo foi removido
  integralmente. As correções S1, S3, S4, S6, S7, S8, S12 (parcial: colunas
  + tabela `user_op_attempts`), S13 e S14 foram dobradas dentro das seções
  originais §A–§Q. §R foi restrito aos invariantes efetivamente
  implementados nesta fatia e continua bloqueando execução por falta das
  12 RPCs faltantes.
- `docs/admin-users-server-functions-v18.ts`: **inalterado** desde r2.
  O TypeScript ainda não está alinhado ao SQL r3-a. Não revisar esta fatia
  como pacote funcional completo. O alinhamento TS ↔ SQL ocorrerá no r3-b.
- Demais Markdowns: alterados apenas quando o texto anterior contradizia
  diretamente o novo comportamento em §A–§R.

## Fatias posteriores (não incluídas no r3-a)

- **r3-b:** criar e alinhar todas as RPCs faltantes e o TypeScript integral
  (S5, S10, S11 completo, S22, S23, S24, S25 dentro de §F/§G, mais o teste
  automático `RPCs_TS EXCEPT RPCs_SQL = ∅`).
- **r3-c:** registry, emissores históricos, guards de mutação, envelope,
  policies, matriz role×action e extras (S15–S21).
- **r3-d:** documentação final, testes integrais e pacote candidato à
  aprovação.

## Arquivos do ZIP r3-a (18 arquivos)

Os SHA-256 individuais dos arquivos e do próprio manifesto **não constam
aqui**. O hash do manifesto vive em `docs/admin-users-v18-manifest.sha256`.
O SHA-256 do ZIP é publicado apenas na resposta do chat que anexa o
arquivo, nunca dentro do ZIP.

| Arquivo | Alterado nesta fatia? |
|---|---|
| admin-users-v18-plan.md | não |
| admin-users-migration-v18.sql | **sim** (S1, S3, S4, S6, S7, S8, S12 parcial, S13, S14) |
| admin-users-server-functions-v18.md | sim (nota de desalinhamento com r3-a) |
| admin-users-server-functions-v18.ts | não |
| admin-users-test-plan-v18.md | sim (somente testes do escopo r3-a) |
| admin-users-acl-snapshot-v18.md | sim |
| admin-users-policies-snapshot-v18.md | não |
| admin-users-audit-registry-preview-v18.md | não |
| admin-users-baseline-check-v18.md | não |
| admin-users-role-baseline-v18.md | não |
| admin-users-extra-permissions-schema-v18.md | não |
| admin-users-first-access-audit-v18.md | sim |
| admin-users-triggers-audit-v18.md | sim |
| admin-users-v18-manifest.md | **sim** (este arquivo) |
| admin-users-admin-unconfirmed-v18.md | não |
| admin-users-role-decisions-v18.md | não |
| admin-users-role-repair-v18.sql | não |
| admin-users-unique-index-strategy-v18.md | sim |

## Correções aplicadas in-place em r3-a

| # | Item | Onde foi dobrado |
|---|------|------------------|
| S1 | 5 UUIDs reais das rotas homologadas | §R (dentro de `v_uuids`) |
| S3 | UNIQUE user_roles bloqueia deploy | §C.2 (RAISE EXCEPTION, sem NOTICE) |
| S4 | Proibir DELETE em user_roles | §C.2 (REVOKE DELETE) + probe em §R |
| S6 | confirm_admin_change → first_access_admin_confirmed | §H `consume_invitation` |
| S7 | KEY_ADMIN_POOL = `pg_advisory_xact_lock(738001)` | §B `lock_admin_pool` + probe §R |
| S8 | Ordem canônica dos locks em A17 | §F `rpc_admin_user_finalize_first_access` + probe §R |
| S12 (parcial) | Tabela `public.user_op_attempts` + colunas `current_attempt_id/retries/abandoned` nas ops-pai | §C.5.1 + probe §R |
| S13 | Retirada de DML direto de `service_role` | §M ACL + probe §R |
| S14 | ACL de RPCs por assinatura literal | §Q dicionário nome→assinatura |
| — | `actor_user_id` (auth) em `user_audit_log` | §C.10 + emissores atualizados em §F/§H |

## Correções ainda pendentes (r3-b / r3-c / r3-d)

- S5, S10, S11 (fluxo assimétrico com RPCs disable/reactivate reais), S22,
  S23, S24, S25 — dependem das 12 RPCs faltantes → **r3-b**.
- S9, S15, S16, S17, S18, S19, S20, S21, S26 — registry, emissores,
  guards, envelope, policies, matriz e verificação total de 33 assinaturas
  → **r3-c**.
- Documentação final e testes integrais → **r3-d**.

Fim.
