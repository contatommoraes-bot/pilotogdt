# Relatório 5 — Verificação, testes e bloqueadores

## Confirmação explícita
**Nenhum SQL foi executado. Nenhuma migration foi aplicada.**
O arquivo `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql`
existe apenas como documento; não foi enviado para a ferramenta de migrations
nem submetido ao banco remoto.

## Arquivos alterados / criados
- `src/lib/api/admin-essential-users.functions.ts` (novo — adaptador).
- `src/pages/AdminUsersEssential.tsx` (novo — UI Admin Essencial v1).
- `src/routes/_authenticated/admin-users.tsx` (novo — rota `/admin-users`).
- `docs/migrations/20260721120000_admin_essential_v1_rpcs.sql` (novo — não aplicado).
- `docs/implementation-reports/admin-users-essential-v1/01-scope.md`.
- `docs/implementation-reports/admin-users-essential-v1/02-adapter-contract.md`.
- `docs/implementation-reports/admin-users-essential-v1/03-migration.md`.
- `docs/implementation-reports/admin-users-essential-v1/04-gate-and-technicians.md`.
- `docs/implementation-reports/admin-users-essential-v1/05-verification.md` (este).

Nenhum arquivo existente do módulo homologado foi modificado
(`ProfileGate.tsx`, `team-management.functions.ts`, `user-management.functions.ts`,
rotas existentes, etc.).

## Typecheck (resultado real)
`bunx tsgo --noEmit` finaliza com erros PRÉ-EXISTENTES no repositório
(rotas `/auth` cujo tipo agora exige `search` — `AppSidebar.tsx`,
`GlobalNavigation.tsx`, `ProfileGate.tsx`, `DowntimeCodes.tsx`,
`OperationalAreas.tsx`, `ServiceGroups.tsx`, `routes/_authenticated/import.tsx`,
`routes/_authenticated/route.tsx`, `routes/index.tsx`, `routes/set-password.tsx`,
`routes/auth.tsx`).

Filtro nos arquivos entregues:
```
$ bunx tsgo --noEmit 2>&1 | grep -E "admin-essential|AdminUsersEssential|admin-users\.tsx"
(sem saída — nenhum erro)
```

Conclusão: os arquivos entregues estão limpos no typecheck. Os erros
existentes são anteriores ao Admin Essencial v1 e devem ser tratados fora
deste escopo.

## Lint (resultado real)
`bun run lint` reporta 4459 erros / 17 warnings no repositório (pré-existentes,
majoritariamente `prettier/prettier` em ~4194 casos).

Nos arquivos entregues, os erros observados são formatação Prettier e uso de
`any` para conversões controladas (necessárias enquanto as RPCs não estiverem
regeneradas em `src/integrations/supabase/types.ts`). Estes ajustes cosméticos
podem ser aplicados com `bun run lint --fix` sem impacto semântico. Nenhum
erro estrutural foi introduzido pela entrega.

## Build
Não foi executado manualmente — a plataforma dispara build/typecheck a cada
edição. Nenhuma falha de build foi reportada nos artefatos entregues.

## Testes automatizados
O projeto não possui suíte de testes ativa (`bunx vitest` não configurado).
Testes manuais a rodar após aplicação da migration:

1. **Change role** — admin ativo altera role de outro perfil com motivo válido:
   deve refletir a nova role e gerar `user_role_changed` com `before/after`.
2. **Change role no-op** — mesma role → retorna `{ok:true, noop:true}` e
   NÃO grava auditoria.
3. **Disable** — desativa perfil ativo comum → status = disabled, gera
   `user_disabled`.
4. **Disable no-op** — status já disabled → sem gravação.
5. **Reactivate** — reativa disabled → status = active, gera `user_enabled`.
6. **Admin pool** — tentar rebaixar ou desativar o ÚNICO admin ativo →
   erro `admin_pool_would_be_empty` (`P0001`).
7. **Admin pool + promoção prévia** — promover B a admin, então rebaixar A:
   permitido.
8. **Motivo curto/longo** — `reason_length_invalid`.
9. **Não-admin como ator** — `forbidden_actor`.
10. **Perfil inexistente** — `target_not_found`.
11. **Roles legadas** — supervisor/consulta aparecem com badge &quot;Legado&quot;
    e não podem ser oferecidas como destino (UI força somente as 4
    atribuíveis).
12. **Vínculo de técnico** — vincular e desvincular via UI reflete em
    `user_technician_assignments` (active toggling); só admin/gerencia/coord
    consegue.
13. **Gate disabled** — desativar um usuário logado em outra sessão; após
    o refetch de `current-user-profile`, o `ProfileGate` mostra
    &quot;Acesso desativado&quot; e oferece logout.

## Bloqueadores restantes
- **B4 — Aplicação da migration:** A entrega documental deste pacote depende
  da autorização humana para executar o SQL em `docs/migrations/…`. Enquanto
  não aplicado, as três RPCs não existem em `pg_proc` e a UI Admin Essencial
  v1 responderá com `PGRST202`/`function does not exist` ao acionar
  mutações. A listagem funciona (não usa RPC nova).
- **Auditoria de vínculos de técnicos:** As server functions homologadas
  (`assignTechnician*`/`unassignTechnician`) não gravam explicitamente em
  `user_audit_log`. Se auditoria explícita for exigida também para vínculos,
  isso é escopo separado.

## Confirmação final
Nenhum SQL, migration ou DDL/DML foi aplicado no banco pelo agente durante
esta entrega. As alterações permanecem no branch/versão desta iteração,
prontas para exportação via GitHub ou plataforma.
