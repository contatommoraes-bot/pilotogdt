# Admin Essencial v1-r2 — Escopo

Objetivo: desbloquear a construção dos módulos Controlador e Supervisor sem
aplicar (parcial ou integralmente) o pacote documental r3-b.3.14.

## Dentro do escopo
- Página `/admin-users` (`src/pages/AdminUsersEssential.tsx`) para:
  - listagem, busca e filtros (perfil / status / legado);
  - alteração de perfil entre `admin`, `gerencia`, `coordenacao`, `supervisao`;
  - desativação de usuários (`active|pending → disabled`);
  - reativação de usuários (`disabled → active`);
  - migração de perfis legados (`supervisor`, `consulta`) para um dos quatro
    perfis atribuíveis via ação dedicada "Migrar perfil".
- Migration documental (não aplicada) com três RPCs SECURITY DEFINER
  protegidas por advisory lock `738001` e proteção do Admin Pool.
- Adaptador `src/lib/api/admin-essential-users.functions.ts` que encapsula
  a autoridade temporária de role/status em `public.user_profiles` e valida
  estritamente o envelope de retorno das RPCs.

## Fora do escopo desta versão
- Convite de novos usuários (`inviteUser`), reenvio de convite e geração
  de link de acesso (`generateAccessLink`): temporariamente desabilitados
  e mantidos como stubs que rejeitam com `provisioning_temporarily_disabled`.
- Vínculo/desvínculo de técnicos por dentro do Admin Essencial: a coluna
  Técnicos é somente leitura; toda mutação ocorre em `/team`.
- Convites endurecidos, Auth ban/unban, retries, watchdog, reconciliação
  ou qualquer item do pacote r3-b.3.14.
- Migração para `public.user_roles` (substituição futura deve alterar
  apenas o adaptador, mantendo os tipos e assinaturas exportados).

## Autoridade temporária
- `public.user_profiles.role` e `public.user_profiles.status` continuam
  sendo a fonte autoritativa até a introdução formal de `user_roles`.
- Mutações em `role` e `status` ocorrem **exclusivamente** por meio das
  três RPCs SECURITY DEFINER da migration documental.
