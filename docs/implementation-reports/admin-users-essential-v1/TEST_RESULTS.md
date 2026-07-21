# Admin Essencial v1-r2 — Test Results

Todos os comandos foram executados dentro do sandbox do projeto no
diretório raiz. Nenhuma migration, SQL, DDL ou DML foi aplicado ao banco.

## 1. Typecheck

Comando:
```
bunx tsgo --noEmit
```
Código de saída: `0`.
Saída: nenhuma mensagem (silêncio = sucesso).

## 2. Build

Comando:
```
bun run build
```
Código de saída: `0`.
Resumo da saída (final):
```
✓ built in 18.32s
[nitro] ℹ Using auto generated worker name: tanstack-start-ts
ℹ Generated dist/server/wrangler.json
ℹ Generated .wrangler/deploy/config.json
ℹ Generated dist/client/_headers
ℹ Generated dist/nitro.json
[nitro] ✔ You can preview this build using npx vite preview
[nitro] ✔ You can deploy this build using npx nitro deploy --prebuilt
```
Reexecução após `prettier --write`: código de saída `0`, mesma
finalização.

## 3. Lint (arquivos alterados)

Comando:
```
bunx eslint \
  src/lib/api/admin-essential-users.functions.ts \
  src/lib/api/user-management.functions.ts \
  src/pages/UserManagement.tsx \
  src/pages/AdminUsersEssential.tsx
```
Código de saída após `prettier --write`: `1`.

Resumo: 11 erros e 3 warnings restantes, **todos** da regra
`@typescript-eslint/no-explicit-any` em pontos herdados do baseline r1
(assinatura `assertAdmin(supabase: any, ...)`, cast pontual sobre linhas
de `supabaseAdmin.from(...)`, `catch (e: any)` em handlers de toast).
Nenhum é bloqueio funcional; a política do projeto trata esta regra como
`error` em novos códigos e permanece nos módulos legados. Não foi
autorizada refatoração de tipagem para r2. Detalhamento em
`lint2.out` do sandbox.

## 4. Prettier

Comando:
```
bunx prettier --write \
  src/lib/api/admin-essential-users.functions.ts \
  src/lib/api/user-management.functions.ts \
  src/pages/UserManagement.tsx \
  src/pages/AdminUsersEssential.tsx
```
Código de saída: `0`. Todos os 4 arquivos reformatados.

## 5. Buscas estáticas

### 5.1 Escritas em `user_profiles`

Comando:
```
rg -n "user_profiles" src/ | rg "\.update\(|\.upsert\(|\.insert\("
```
Resultado (única linha):
```
src/lib/api/user-management.functions.ts:166:
  const { error } = await supabaseAdmin.from("user_profiles").update(patch).eq("id", data.id);
```
- `patch` só contém `full_name` (garantido pelo validator e pelo handler
  de `updateUserProfile`).
- Não existe mais `.upsert(user_profiles ...)` no código.
- Não existe `.insert(user_profiles ...)` no código.

Além dessa, `touchLastLogin` executa `.update({ last_login_at })` em
`user_profiles`. Ambas as escritas cobrem exclusivamente campos não
autoritativos.

### 5.2 Literais `role`/`status` em objetos gravados

Comando:
```
rg -n "role:|status:" \
  src/lib/api/user-management.functions.ts \
  src/lib/api/admin-essential-users.functions.ts
```
Resultado: apenas ocorrências em **assinaturas de tipos**, **projeções
de leitura** e **argumentos das RPCs** (`_new_role: data.new_role`).
Nenhuma linha grava esses campos como payload de `.update / .upsert /
.insert`.

### 5.3 Chamadas funcionais a `inviteUser` e `generateAccessLink`

Comando:
```
rg -n "inviteUser|generateAccessLink" src/ | grep -v "user-management.functions.ts"
```
Resultado: **vazio**. Fora da definição dos stubs, nenhum arquivo em
`src/` referencia `inviteUser` ou `generateAccessLink`. `UserManagement.tsx`
não importa mais esses símbolos.

Comando adicional confirmando as definições como stubs:
```
rg -n "PROVISIONING_DISABLED_MESSAGE" src/
```
Resultado:
```
src/lib/api/user-management.functions.ts:56:const PROVISIONING_DISABLED_MESSAGE =
src/lib/api/user-management.functions.ts:113:    throw new Error(PROVISIONING_DISABLED_MESSAGE);
src/lib/api/user-management.functions.ts:181:    throw new Error(PROVISIONING_DISABLED_MESSAGE);
```
Ambos os stubs rejeitam **antes** de qualquer chamada a Auth ou banco.

## 6. Ausência de escrita direta em role/status

Confirmado pelas buscas 5.1 e 5.2. As únicas alterações a
`user_profiles.role` e `user_profiles.status` acontecem dentro das três
RPCs SECURITY DEFINER da migration documental (`change_role`,
`disable_user`, `reactivate_user`). Nenhum handler de server function ou
componente cliente possui caminho de escrita para esses campos.

## 7. Banco de dados

Nenhuma migration, DDL ou DML foi aplicado. A migration documental
`docs/migrations/20260721120000_admin_essential_v1_rpcs.sql` permanece
somente como texto, aguardando autorização externa. Os probes em
`POST_APPLY_PROBES.sql` não foram executados nesta rodada.
