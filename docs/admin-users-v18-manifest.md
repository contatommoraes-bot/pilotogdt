# admin-users-v18-manifest.md (revisão r2)

Pacote documental v18-r2. **Inerte**. Nenhum arquivo fora de `docs/` foi modificado. Nenhum SQL foi executado. Nenhuma migration real foi criada em `supabase/migrations/`.

## Arquivos (17 docs + 1 TypeScript = 18)

| Arquivo | SHA-256 | Linhas antes | Linhas depois |
|---------|---------|-------------:|--------------:|
| admin-users-v18-plan.md | `09d9780196a771b0d811d27298f41400b5de520bd478d418b987f4b6dcdd9dd3` | 81 | 124 |
| admin-users-migration-v18.sql | `ce841c19290a923b4a4bbf061eba70a607c6c60adfe19b4a1487eb462c7d8d14` | 2056 | 2322 |
| admin-users-server-functions-v18.md | `a33c79f4e305b10910d922456fd65d9ee309e18fba121142c25d3ed26598dd37` | 60 | 78 |
| admin-users-server-functions-v18.ts | `94c6a39e3b59e62a4ef9af852e5bede43ab0f40feee88172b516a79af2b6f090` | novo | 440 |
| admin-users-test-plan-v18.md | `7d710b4eaf325f5963836b432cdc3556bdecc17c447ad54c93efcdb62f857568` | 94 | 116 |
| admin-users-acl-snapshot-v18.md | `2845e46443c968c135e735a2cb0f2200c6407f6cc2343639855ccb76862c91a9` | 37 | 47 |
| admin-users-policies-snapshot-v18.md | `dd3e7df2bbfbf6fc68e32c602fb965c3210e382462f3bc355af195a9a9b9bc58` | 34 | 44 |
| admin-users-audit-registry-preview-v18.md | `7c6972bd0c6e0515cce171f44184434992baf76c8fd4888c75d62ca302dded95` | 43 | 61 |
| admin-users-baseline-check-v18.md | `40e5d0b3288f8a35a703d09c3d70978cdcdbf73ce6db2f79248002db549e724b` | 44 | 62 |
| admin-users-role-baseline-v18.md | `77f3532c06d94cd283919c6ebe7c80c04fc42ab8f2ca8c4eb1c94f5089349c8e` | 45 | 64 |
| admin-users-extra-permissions-schema-v18.md | `3c15c91f329f1870366453479d64c13d145bf373e413d78adb5b4ef77ec760b7` | 16 | 30 |
| admin-users-first-access-audit-v18.md | `6643cc4c669003b8c0923e139bf07bc1e9682b974f60dc57715273cd3d9e22b0` | 39 | 55 |
| admin-users-triggers-audit-v18.md | `337b2b4218cb11012cdcef4e061c974951963b3d50546b430779fca5383603cd` | 29 | 45 |
| admin-users-v18-manifest.md | `275420c9951b768a09d311e3390d3090ba129140200b319c7409055621c1ed74` | 53 | 69 |
| admin-users-admin-unconfirmed-v18.md | `3784a7704693e349c57de366f0d4de563f4e6e3fb71beb3c457fcb54dc021b67` | 24 | 24 |
| admin-users-role-decisions-v18.md | `a46ed517f6a2d347accb081da93168d614cf20bf530431e206ddce46dba9fee8` | 23 | 23 |
| admin-users-role-repair-v18.sql | `f3d4b49db6e13591bce07bbdfd332da9c4502e0f0c2c4b2adb898083ecd352aa` | 36 | 36 |
| admin-users-unique-index-strategy-v18.md | `c14be0101a44cb2d3f0d35ef901bc28f6a73d07f729a1edb9844bd5970c1ff69` | 28 | 28 |

## As 26 correções r2

| # | Item | Arquivo(s) afetado(s) | Seção |
|---|------|-----------------------|-------|
| S1 | 5 UUIDs reais das rotas | migration-v18.sql | §R (l.1932–1939) |
| S2 | Server functions integrais em TS | server-functions-v18.ts (novo) | corpo completo |
| S3 | UNIQUE user_roles bloqueia deploy | migration-v18.sql | §S3 |
| S4 | REVOKE DELETE em user_roles | migration-v18.sql | §S4 |
| S5 | Convite sem supervisor/consulta | migration + server-functions.ts | §S5 |
| S6 | confirm_admin_change propagado | migration-v18.sql | §S6 |
| S7 | pg_advisory_xact_lock(738001) | migration-v18.sql | §S7 |
| S8 | Ordem de locks em A17 | migration + first-access-audit-v18.md | §S8 |
| S9 | metadata_incidents multi-ocorrência | migration-v18.sql | §S9 |
| S10 | post_invite_start endurecido | migration-v18.sql | §S10 |
| S11 | Status ↔ Auth assimétrico | migration + server-functions.ts | §S11 |
| S12 | Attempts com IDs, retries, timeout | migration-v18.sql | §S12 |
| S13 | service_role sem DML | migration + acl-snapshot-v18.md | §S13 |
| S14 | REVOKE por assinatura antes de GRANT | migration + acl-snapshot | §S14 |
| S15 | Policies alinhadas | migration + policies-snapshot | §S15 |
| S16 | actor_user_id + actor_profile_id | migration + audit-registry-preview | §S16 |
| S17 | Registry com 38 actions | migration + audit-registry-preview | §S17 |
| S18 | Adaptação de emissores históricos | migration + triggers-audit | §S18 |
| S19 | Guards nas tabelas-fonte | migration + triggers-audit | §S19 |
| S20 | envelope_valid completo | migration-v18.sql | §S20 |
| S21 | Matriz role×action corrigida | migration + role-baseline + extra-permissions-schema | §S21 |
| S22 | Reserva com constraints terminais | migration-v18.sql | §S22 |
| S23 | Access link endurecido | migration + server-functions.ts | §S23 |
| S24 | Reconciliação real de convite | migration + server-functions.ts | §S24 |
| S25 | Conclusões verificam Auth real | migration-v18.sql | §S25 |
| S26 | §R endurecido com assinaturas exatas | migration-v18.sql | §S26 |

## Confirmações obrigatórias

- ✅ Nenhum arquivo fora de `docs/` foi modificado nesta revisão r2.
- ✅ Nenhum SQL foi executado (o §A da migration mantém o guardrail).
- ✅ Nenhuma migration real foi criada em `supabase/migrations/`.
- ✅ `src/` intacto.
- ✅ Formato de entrega em ZIP mantido.

## SHA-256 final do ZIP

Calculado após o empacotamento e anexado abaixo por relatório separado.
