# Relatório 4 — Gate de acesso e vínculos com técnicos

## Gate de disabled — status já centralizado
Componente: `src/components/ProfileGate.tsx` (montado em
`src/routes/_authenticated/route.tsx` via `<ProfileGate><Outlet/></ProfileGate>`).
Sempre que `useCurrentProfile()` retorna `status !== 'active'`, o gate
substitui todo o conteúdo autenticado por uma mensagem &quot;Acesso desativado&quot;
com botão de logout. Todas as rotas operacionais estão sob
`_authenticated/`, então nenhuma verificação página a página é necessária.

Consequência exigida (&quot;sessão já autenticada perde acesso operacional
após o status mudar para disabled&quot;) já ocorre naturalmente:
- Ao mudar `status → disabled`, o próximo refetch do
  `useQuery(['current-user-profile'])` (invalidação por sinal de foco,
  navegação, ou `invalidateQueries`) devolve `status='disabled'` e o gate
  aciona a mensagem bloqueada.
- Para tornar a expulsão determinística no roteiro de teste, basta chamar
  `queryClient.invalidateQueries({ queryKey: ['current-user-profile'] })`
  após a mutação de disable ou aguardar o ciclo natural de refetch.

Nenhuma alteração foi feita em `ProfileGate.tsx` — o comportamento já atende
o requisito de gate central.

## Vínculos com técnicos — mecanismo homologado
Tabela real: `public.user_technician_assignments` (colunas: `id`,
`user_profile_id`, `technician_id`, `active`, `assigned_by`, `created_at`,
`updated_at`; unique em `(user_profile_id, technician_id)`).

RLS: `is_management(auth.uid())` para escrita; leitura própria adicional.

Não existem RPCs `rpc_*_assign*` no banco. As operações oficiais em uso hoje
pelo módulo homologado são as server functions em
`src/lib/api/team-management.functions.ts`:
- `listTeamTechnicians` — via RLS.
- `assignTechnician` — upsert com reativação de par (idempotente).
- `assignTechniciansBatch` — lote idempotente.
- `unassignTechnician` — soft delete (`active=false`).
- `assigned_by` derivado do `user_profiles.id` do ator; auditoria via
  triggers/logs existentes do módulo (não foram reintroduzidas cópias).

A UI Admin Essencial v1 consome **exclusivamente** essas funções. Nenhum
INSERT/UPDATE direto foi adicionado ao adaptador ou à página.

## Observação técnica
Se, no futuro, o time preferir mover assign/unassign para RPCs
`SECURITY DEFINER` com auditoria explícita em `user_audit_log`
(actions `user_technician_assigned` / `user_technician_unassigned`), isso
será um bloco separado — fora do escopo Essencial v1.
