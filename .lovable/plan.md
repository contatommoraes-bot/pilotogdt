
# Correção controlada — GEO manual da Base Operacional (revisado)

Escopo mínimo, dois arquivos. Sem migration, sem DDL, sem correção
massiva de dados.

## Arquivos afetados

- `src/lib/api/geocoding.functions.ts`
- `src/pages/TechniciansBase.tsx`

## 1. Backend — `updateAddressGeocoding`

### Contrato

- `inputValidator` ganha campo opcional
  `context?: 'technician_base'` (tipado, não boolean genérico).
- Validação de área via `validateCoordAgainstArea` é dispensada
  **somente** quando `context === 'technician_base'` e apenas no
  cenário em que `city`/`state` do endereço estão ausentes. Demais
  chamadores e demais validações geográficas específicas já existentes
  seguem o comportamento atual.
- Validação de coordenadas no backend, obrigatória em todos os
  contextos:
  - `Number.isFinite(latitude)` e `Number.isFinite(longitude)`;
  - `latitude` entre `-90` e `90`;
  - `longitude` entre `-180` e `180`.
  - Falha → `{ success:false, reason:"INVALID_COORDS", message:"..." }`,
    sem tocar em `addresses`, `address_corrections`,
    `operational_visits` ou RPC.
  - **Não** introduzir faixas fixas regionais (LAT `-1.7/-1.0`, LNG
    `-48.8/-48.2`) no backend — elas restringiriam a
    Belém/Ananindeua e bloqueariam bases válidas em outras áreas
    operacionais (Castanhal, Paragominas etc.). A faixa restrita
    permanece apenas na UI atual, sem novo espelhamento no backend.
- Permissão via `assertCanAct(..., "fix_geo")` preservada.
- Tratamento de `manual_correction` prévio preservado.

### Ordem de persistência

1. **UPDATE principal primeiro** em `public.addresses`:

   ```
   .update({
     latitude, longitude, lat, lng,
     geocoding_status: data.isManual ? 'manual' : data.status,
     manual_correction: data.isManual || current?.manual_correction,
     last_geocoded_at: now()
   })
   .eq("id", data.addressId)
   .select("id, latitude, longitude, lat, lng, geocoding_status, manual_correction, last_geocoded_at")
   .maybeSingle()
   ```

2. Tratamento de erro do UPDATE principal:
   - Se `error` estiver presente, **não** existe linha válida para
     seguir. O tratamento atual de conflito de unicidade só é
     preservado se, além de identificar o conflito, resolver
     explicitamente e obter a linha realmente persistida (por exemplo,
     `select().eq("id", data.addressId).maybeSingle()` bem-sucedido
     apontando para o mesmo `addressId`). Se isso não ocorrer:
     - não executar `address_corrections`;
     - não executar RPC de backfill;
     - não atualizar `operational_visits`;
     - retornar
       `{ success:false, reason:"ADDRESS_NOT_UPDATED", message:"..." }`
       ou propagar o erro original com `throw` (comportamento atual);
     - nunca continuar para efeitos secundários sem linha confirmada.

3. Confirmar persistência (após UPDATE sem erro):
   - `row !== null` (exatamente uma linha);
   - `row.id === data.addressId`;
   - `Number(row.latitude)` e `Number(row.longitude)` coincidem com o
     enviado por tolerância numérica (`Math.abs(diff) < 1e-6`);
     mesma comparação em `lat`/`lng`. Sem igualdade textual/estrita.

4. Se zero linhas ou divergência:
   - **não** executar `address_corrections`, backfill nem UPDATE em
     `operational_visits`;
   - retornar
     `{ success:false, reason:"ADDRESS_NOT_UPDATED",
        message:"Nenhum endereço atualizado (id inexistente, bloqueado ou divergência de valores persistidos)." }`.

5. Somente com GEO principal confirmada, executar os efeitos
   secundários, cada um em `try/catch` isolado, acumulando warnings:
   - `insert public.address_corrections` (usa `data.reason`, `userId`);
   - `rpc backfill_address_coords_to_visits`;
   - `update public.operational_visits set snapshot_latitude,
     snapshot_longitude, geo_source='manual_correction_v5'
     where address_id = data.addressId`.
   Falha aqui **não** derruba a GEO: retorno permanece
   `success:true` com `warnings: string[]`.

### Envelope de retorno

Sucesso:

```
{
  success: true,
  addressId,
  latitude,
  longitude,
  geocodingStatus,
  manualCorrection,
  warnings?: string[]
}
```

Falha:

```
{
  success: false,
  reason: "INVALID_COORDS" | "NO_AREA" | "ADDRESS_NOT_UPDATED" | ...,
  message: string
}
```

Compatível com callers existentes: campos adicionados, nenhum removido.

## 2. Frontend — `handleSaveManualGeo` em `TechniciansBase.tsx`

- Passar `context:'technician_base'` para `updateGeocodingFn`.
- Guardar o retorno em `result`.
- Considerar a operação concluída somente quando
  `result?.success === true`.

Quando `result?.success !== true`:

- exibir:
  `toast.error(result?.message ?? "Não foi possível salvar a GEO manual.")`;
- manter o painel aberto;
- manter latitude, longitude e observação preenchidas;
- não executar `fetchTechnicians`;
- não limpar `manualCoords`;
- não exibir "Base OK";
- encerrar o handler com `return`.

Quando `result?.success === true`:

- exibir o toast de sucesso da GEO;
- se `result.warnings` possuir itens, exibir também `toast.warning`
  com os avisos;
- fechar o painel;
- limpar `manualCoords`;
- preservar `selectedId`;
- executar `await fetchTechnicians()` para atualizar badge, mapa e
  coordenadas do mesmo técnico.

Se o refetch falhar após a GEO ter sido salva:

- não informar que o salvamento falhou;
- exibir aviso de que a GEO foi salva, mas a tela não pôde ser
  atualizada;
- orientar o recarregamento da página.

O `try/catch` deve distinguir:

- falha da chamada de salvamento: toast de erro;
- falha apenas no refetch após `success:true`: toast de aviso, pois a
  GEO já foi persistida.

## 3. Verificação (manual, contra o preview)

1. Address com `city/state` nulos + `context:'technician_base'`
   → GEO persiste, `manual_correction=true`, status `manual`,
   badge muda para "Base OK".
2. Mesmo address, chamada sem contexto → `NO_AREA` preservado.
3. Backend responde `success:false` → toast de erro; painel aberto;
   formulário preenchido; sem "Base OK".
4. `addressId` inexistente → `ADDRESS_NOT_UPDATED`; nenhum efeito
   secundário executado; sem toast de sucesso.
5. Alterar GEO já existente → valores substituídos e visíveis após
   refetch.
6. Só latitude ou só longitude, NaN, ou fora dos limites globais
   (`|lat|>90`, `|lng|>180`) → bloqueado no backend com
   `INVALID_COORDS`. A restrição regional continua sendo apenas do
   cliente, para não bloquear outras áreas operacionais.
7. Coordenada válida do caso WELLINGTON PAIXAO DA CUNHA
   (`927f0b37…`, `city/state` nulos) → badge "Base OK" e mapa com a
   nova coordenada.
8. Simular falha em efeito secundário (ex.: RPC indisponível) →
   retorno `success:true` com `warnings`, GEO persistida, aviso
   exibido.

## 4. Fora de escopo

- Nenhuma migration, DDL, alteração de policies/grants.
- Nenhum backfill de `city/state` em `addresses`.
- Nenhuma mudança em rotas, deduplicação, `attendance_hash`,
  `operational_visits` além do UPDATE já existente por `address_id`.
- Nenhuma alteração em outros consumidores de
  `updateAddressGeocoding`.

## 5. Relatório final

Causa raiz, arquivos alterados, contrato antes/depois, implementação de
`context:'technician_base'`, nova ordem de persistência (UPDATE antes,
efeitos secundários depois), detecção de zero linhas com tolerância
numérica, tratamento de `success:false` no cliente, casos verificados,
confirmação explícita de: sem migration, sem alteração estrutural no
banco, sem impacto em rotas/visitas/dedup.
