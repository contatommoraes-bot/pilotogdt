import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { assertCanAct, assertCanSeeTechnician } from "./_authz";


/**
 * Validação geográfica parametrizada por área operacional (public.operational_areas).
 * Substitui a antiga OPERATIONAL_AREA fixa da Grande Belém.
 *
 * Resultados possíveis:
 *  - { ok: true, area }               -> coord dentro da caixa da cidade/UF
 *  - { ok: false, reason: 'NO_AREA' } -> não há área operacional ativa para (city, state)
 *  - { ok: false, reason: 'OUT_OF_AREA', area } -> coord fora da caixa
 */
export type AreaValidation =
  | { ok: true; area: { id: string; name: string; city: string; state: string } }
  | { ok: false; reason: "NO_AREA"; message: string }
  | { ok: false; reason: "OUT_OF_AREA"; message: string; area: { id: string; name: string; city: string; state: string } };

export async function validateCoordAgainstArea(
  supabase: any,
  city: string | null | undefined,
  state: string | null | undefined,
  lat: number,
  lng: number,
): Promise<AreaValidation> {
  const c = (city || "").toUpperCase().trim();
  const s = (state || "").toUpperCase().trim();

  if (!c || !s) {
    return {
      ok: false,
      reason: "NO_AREA",
      message: "Cidade sem área operacional configurada. Cadastre a área antes de corrigir GEO.",
    };
  }

  const { data: areas, error } = await supabase
    .from("operational_areas")
    .select("id, name, city, state, lat_min, lat_max, lng_min, lng_max")
    .eq("active", true);

  if (error) {
    // Falha ao consultar → tratar como sem configuração para não aceitar automaticamente.
    console.error("[validateCoordAgainstArea] Falha ao consultar operational_areas:", error);
    return {
      ok: false,
      reason: "NO_AREA",
      message: "Cidade sem área operacional configurada. Cadastre a área antes de corrigir GEO.",
    };
  }

  const match = (areas || []).find(
    (a: any) => (a.city || "").toUpperCase() === c && (a.state || "").toUpperCase() === s,
  );

  if (!match) {
    return {
      ok: false,
      reason: "NO_AREA",
      message: `Cidade sem área operacional configurada (${c}/${s}). Cadastre a área antes de corrigir GEO.`,
    };
  }

  const inside =
    lat >= match.lat_min && lat <= match.lat_max && lng >= match.lng_min && lng <= match.lng_max;

  if (!inside) {
    return {
      ok: false,
      reason: "OUT_OF_AREA",
      message: `Coordenada fora da área operacional de ${match.city}/${match.state}.`,
      area: { id: match.id, name: match.name, city: match.city, state: match.state },
    };
  }

  return {
    ok: true,
    area: { id: match.id, name: match.name, city: match.city, state: match.state },
  };
}


/**
 * Normaliza um logradouro expandindo abreviações comuns.
 */
export function normalizeLogradouro(logradouro: string): string {
  if (!logradouro) return logradouro;
  
  const substitutions: Record<string, string> = {
    'PSG': 'PASSAGEM',
    'R': 'RUA',
    'R.': 'RUA',
    'AV': 'AVENIDA',
    'AV.': 'AVENIDA',
    'EST': 'ESTRADA',
    'ROD': 'RODOVIA',
    'TV': 'TRAVESSA',
    'TRAV': 'TRAVESSA',
    'CJ': 'CONJUNTO',
    'CONJ': 'CONJUNTO',
    'AL': 'ALAMEDA',
    'VL': 'VILA',
    'PÇ': 'PRAÇA',
    'PRACA': 'PRAÇA',
    'PCA': 'PRAÇA'
  };

  let normalized = logradouro.trim().toUpperCase();
  
  // Tenta expandir se a abreviação for o primeiro termo
  const parts = normalized.split(/\s+/);
  if (parts.length > 0) {
    const firstWord = parts[0].replace(/[.,]$/, ''); // Remove ponto final ou vírgula se houver
    const firstWordWithDot = parts[0];
    
    if (substitutions[firstWordWithDot]) {
      parts[0] = substitutions[firstWordWithDot];
      normalized = parts.join(' ');
    } else if (substitutions[firstWord]) {
      parts[0] = substitutions[firstWord];
      normalized = parts.join(' ');
    }
  }

  return normalized;
}

/**
 * Interface para retorno do Nominatim
 */
interface NominatimResult {
  place_id: number;
  licence: string;
  osm_type: string;
  osm_id: number;
  boundingbox: string[];
  lat: string;
  lon: string;
  display_name: string;
  class: string;
  type: string;
  importance: number;
  address?: {
    road?: string;
    suburb?: string;
    city?: string;
    town?: string;
    municipality?: string;
    village?: string;
    city_district?: string;
    county?: string;
    state?: string;
    postcode?: string;
    country?: string;
  };
}

/**
 * Geocodificação via Nominatim (OpenStreetMap)
 * Implementa estratégia de rate limiting (1 req/s) e retry.
 */
export async function geocodeWithNominatim(
  addressOrComponents: string | {
    street_name?: string | null;
    house_number?: string | null;
    neighborhood?: string | null;
    city?: string | null;
    state?: string | null;
    postal_code?: string | null;
    full_address?: string | null;
  }
): Promise<{ 
  lat: number; 
  lng: number; 
  query_used: string;
  city_used?: string | null;
  normalized_street?: string;
  full_geocode_address?: string;
  nominatim_details?: any;
  nominatim_city?: string;
} | null> {

  try {
    const queries: string[] = [];
    let normalizedStreetName = "";
    let cityUsed: string | null = null;


    if (typeof addressOrComponents === "string") {
      // Para string simples, fazemos uma normalização básica se possível
      const parts = addressOrComponents.split(',');
      if (parts.length > 0) {
        parts[0] = normalizeLogradouro(parts[0]);
      }
      const normalizedString = parts.join(', ');
      
      let query = normalizedString;
      const upperAddr = normalizedString.toUpperCase();
      const hasPA = upperAddr.includes("PA") || upperAddr.includes("PARA");
      const hasBrasil = upperAddr.includes("BRASIL") || upperAddr.includes("BRAZIL");
      
      if (!hasPA || !hasBrasil) {
        if (!upperAddr.includes("ANANINDEUA") && !upperAddr.includes("BELEM")) {
          queries.push(`${normalizedString}, PA, Brasil`);
        } else if (!hasPA) {
          queries.push(`${normalizedString}, PA, Brasil`);
        } else if (!hasBrasil) {
          queries.push(`${normalizedString}, Brasil`);
        }
      } else {
        queries.push(normalizedString);
      }
    } else {
      const { street_name, house_number, neighborhood, city, state, postal_code, full_address } = addressOrComponents;
      
      normalizedStreetName = normalizeLogradouro(street_name || "");
      cityUsed = city || null;
      const uf = state || "PA";
      const pais = "BRASIL";

      // A) logradouro expandido + número + bairro + cidade + UF + CEP + Brasil
      const qAParts = [normalizedStreetName, house_number, neighborhood, cityUsed, uf, postal_code, pais].filter(Boolean);
      if (qAParts.length > 0) queries.push(qAParts.join(", "));

      // B) logradouro expandido + bairro + cidade + UF + CEP + Brasil
      const qBParts = [normalizedStreetName, neighborhood, cityUsed, uf, postal_code, pais].filter(Boolean);
      if (qBParts.length > 0) queries.push(qBParts.join(", "));

      // C) logradouro expandido + cidade + UF + CEP + Brasil
      const qCParts = [normalizedStreetName, cityUsed, uf, postal_code, pais].filter(Boolean);
      if (qCParts.length > 0) queries.push(qCParts.join(", "));

      // D) CEP + cidade + UF + Brasil
      const qDParts = [postal_code, cityUsed, uf, pais].filter(Boolean);
      if (qDParts.length > 0) queries.push(qDParts.join(", "));


      // Fallback para o endereço completo original (mas normalizado)
      if (full_address) {
        const fullParts = full_address.split(',');
        fullParts[0] = normalizeLogradouro(fullParts[0]);
        queries.push(fullParts.join(', '));
      }
    }

    // Remover duplicatas mantendo a ordem
    const uniqueQueries = [...new Set(queries)];

    for (const query of uniqueQueries) {
      console.log(`[Geocoding] Tentando query: ${query}`);
      
      let url = `https://nominatim.openstreetmap.org/search?format=json&q=${encodeURIComponent(query)}&limit=1&addressdetails=1`;
      
      // Se tivermos cidade, tentamos restringir a busca (Belém ou Ananindeua)
      if (cityUsed) {
        const upperCity = cityUsed.toUpperCase();
        if (upperCity.includes("BELEM")) {
          // Bounding box para Belém
          url += `&viewbox=-48.53,-1.49,-48.33,-1.24&bounded=1`;
        } else if (upperCity.includes("ANANINDEUA")) {
          // Bounding box para Ananindeua
          url += `&viewbox=-48.45,-1.43,-48.35,-1.30&bounded=1`;
        }
      }

      const response = await fetch(url, {
        headers: {
          'User-Agent': 'GDT-v2-Logistics-App'
        }
      });

      if (!response.ok) {
        console.error(`Erro Nominatim: ${response.status} ${response.statusText}`);
        continue; // Tenta a próxima query
      }

      const data: NominatimResult[] = await response.json();
      
      if (data && data.length > 0) {
        const result = data[0];
        const nomCity = result.address?.city || result.address?.town || result.address?.municipality || result.address?.village || result.address?.city_district;
        
        return {
          lat: parseFloat(result.lat),
          lng: parseFloat(result.lon),
          query_used: query,
          city_used: cityUsed,
          normalized_street: normalizedStreetName,
          full_geocode_address: result.display_name,
          nominatim_details: result.address,
          nominatim_city: nomCity
        };
      }
      
      // Rate limiting sugerido pelo Nominatim (1 segundo entre requisições)
      await new Promise(resolve => setTimeout(resolve, 1000));
    }

    return null;
  } catch (error) {
    console.error("Falha na geocodificação Nominatim:", error);
    return null;
  }
}

/**
 * Função para buscar ou criar um endereço mestre (Master Address).
 * Garante a reutilização de endereços normalizados.
 */
export async function getOrCreateAddress(
  supabase: any, 
  normalizedAddress: string, 
  originalAddress: string,
  components?: {
    street_name?: string | null;
    house_number?: string | null;
    neighborhood?: string | null;
    city?: string | null;
    state?: string | null;
    postal_code?: string | null;
  },
  auditQuery?: string | null
): Promise<{ id: string; latitude: number | null; longitude: number | null; geocoding_status: string; manual_correction: boolean; created: boolean }> {
  // 1. Tentar buscar primeiro para evitar inserts desnecessários
  const { data: existing, error: fetchErr } = await supabase
    .from("addresses")
    .select("id, latitude, longitude, geocoding_status, manual_correction")
    .eq("normalized_address", normalizedAddress)
    .maybeSingle();

  if (fetchErr) {
    console.error("Erro ao buscar endereço existente:", fetchErr);
    throw fetchErr;
  }

  if (existing) {
    return { ...existing, created: false };
  }

  // 2. Tentar inserir com tratamento de conflito (Upsert)
  // Usamos upsert com onConflict para garantir que se houver uma corrida, não quebre.
  const { data: upserted, error: upsErr } = await supabase
    .from("addresses")
    .upsert({
      normalized_address: normalizedAddress,
      original_address: originalAddress,
      full_address: originalAddress,
      geocoding_status: 'pending',
      retry_count: 0,
      street_name: components?.street_name,
      house_number: components?.house_number,
      neighborhood: components?.neighborhood,
      city: components?.city,
      state: components?.state,
      postal_code: components?.postal_code,
      audit_query: auditQuery
    }, { 
      onConflict: 'normalized_address' 
    })
    .select("id, latitude, longitude, geocoding_status, manual_correction")
    .maybeSingle();

  if (upsErr) {
    // Se ainda der erro (ex: 23505 ou outro), tentamos uma última busca
    console.warn("Conflito detectado no insert de endereço, tentando re-fetch:", upsErr);
    const { data: finalRetry, error: finalErr } = await supabase
      .from("addresses")
      .select("id, latitude, longitude, geocoding_status, manual_correction")
      .eq("normalized_address", normalizedAddress)
      .maybeSingle();

    if (finalRetry) return { ...finalRetry, created: false };
    throw upsErr;
  }

  return { ...upserted, created: true };
}

/**
 * Server fn público: busca-ou-cria um endereço (idempotente).
 * Substitui inserts diretos em addresses feitos pelo frontend.
 */
export const findOrCreateAddress = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { fullAddress: string }) => data)
  .handler(async ({ data, context }) => {
    const normalized = (data.fullAddress || "")
      .toString()
      .toUpperCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "")
      .replace(/\s+/g, " ")
      .trim();
    if (!normalized) throw new Error("Endereço vazio.");
    const result = await getOrCreateAddress(
      context.supabase,
      normalized,
      data.fullAddress,
    );
    return { id: result.id, created: result.created, reused: !result.created };
  });

/**
 * Processa a geocodificação pendente de um endereço.
 */
export const processPendingGeocoding = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { addressId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "retry_geocode");


    const { data: addr, error: fetchErr } = await supabase
      .from("addresses")
      .select("id, full_address, original_address, retry_count, geocoding_status, street_name, house_number, neighborhood, city, state, postal_code")
      .eq("id", data.addressId)
      .single();

    if (fetchErr || !addr) throw new Error("Endereço não encontrado");
    if (addr.geocoding_status === 'completed' || addr.geocoding_status === 'manual') return { success: true };

    const coords = await geocodeWithNominatim({
      street_name: addr.street_name,
      house_number: addr.house_number,
      neighborhood: addr.neighborhood,
      city: addr.city,
      state: addr.state,
      postal_code: addr.postal_code,
      full_address: addr.original_address || addr.full_address
    });

    if (coords) {
      // Validação Geográfica parametrizada por área operacional (city/state).
      const areaCheck = await validateCoordAgainstArea(
        supabase,
        addr.city,
        addr.state,
        coords.lat,
        coords.lng,
      );

      if (!areaCheck.ok) {
        console.warn(
          `[Geocoding] Coord rejeitada para ${data.addressId} (${coords.lat}, ${coords.lng}): ${areaCheck.reason} — ${areaCheck.message}`,
        );

        await supabase
          .from("addresses")
          .update({
            geocoding_status: 'failed',
            last_error: areaCheck.message,
            last_attempt_at: new Date().toISOString(),
            retry_count: (addr.retry_count || 0) + 1,
            audit_query: coords.query_used,
            geocoding_query: coords.query_used,
            geocoding_details: coords.nominatim_details
          })
          .eq("id", data.addressId);

        return { success: false, message: areaCheck.message, reason: areaCheck.reason };
      }


      // Comparação de cidade para detectar divergência
      let status: string = 'completed';
      const excelCity = addr.city?.toUpperCase() || "";
      const nomCity = coords.nominatim_city?.toUpperCase() || "";
      
      if (excelCity && nomCity) {
        // Se o excel diz BELEM e o nominatim diz ANANINDEUA (ou vice-versa)
        const isBelemExcel = excelCity.includes("BELEM");
        const isAnanindeuaExcel = excelCity.includes("ANANINDEUA");
        
        const isBelemNom = nomCity.includes("BELEM");
        const isAnanindeuaNom = nomCity.includes("ANANINDEUA");

        if ((isBelemExcel && isAnanindeuaNom) || (isAnanindeuaExcel && isBelemNom)) {
          status = 'GEO_SUSPEITA';
          console.warn(`[Geocoding] Divergência de cidade detectada para ${data.addressId}: Excel=${excelCity}, Nominatim=${nomCity}`);
        }
      }

      // IMPORTANTE: nunca alteramos normalized_address em UPDATE para evitar
      // violar a unique constraint addresses_normalized_address_unique quando
      // a recomputação coincide com outro endereço já existente.
      const updatePayload: any = {
        latitude: coords.lat,
        longitude: coords.lng,
        lat: coords.lat,
        lng: coords.lng,
        geocoding_status: status,
        last_geocoded_at: new Date().toISOString(),
        audit_query: coords.query_used,
        geocoding_query: coords.query_used,
        geocoding_city: coords.city_used,
        nominatim_city: coords.nominatim_city,
        geocoding_details: coords.nominatim_details,
        full_geocode_address: coords.full_geocode_address,
        last_error: status === 'GEO_SUSPEITA' ? `Cidade divergente: Excel=${excelCity} | Nominatim=${nomCity}` : null,
      };

      const { error: updateErr } = await supabase
        .from("addresses")
        .update(updatePayload)
        .eq("id", data.addressId);

      if (updateErr) {
        // Se ainda assim ocorrer violação de unicidade (qualquer fluxo legado),
        // tratamos como sucesso parcial e logamos, em vez de derrubar o fluxo.
        const msg = (updateErr as any)?.message || String(updateErr);
        if (msg.includes("duplicate key") || msg.includes("addresses_normalized_address_unique")) {
          console.warn("[processPendingGeocoding] Ignorando conflito de unicidade em addresses:", msg);
        } else {
          throw updateErr;
        }
      }

      // Global sync: update all operational_visits that use this address
      await supabase.from("operational_visits").update({
        snapshot_latitude: coords.lat,
        snapshot_longitude: coords.lng,
        geo_source: 'nominatim_sync_v5'
      }).eq("address_id", data.addressId);

      return { success: true, coords, status };
    } else {
      const { error: failErr } = await supabase
        .from("addresses")
        .update({
          geocoding_status: 'failed',
          retry_count: (addr.retry_count || 0) + 1,
          last_error: "Nominatim: Endereço não encontrado após múltiplas tentativas",
          last_attempt_at: new Date().toISOString()
        })
        .eq("id", data.addressId);

      if (failErr) throw failErr;
      return { success: false, message: "Geocodificação falhou" };
    }
  });

/**
 * Atualiza a geocodificação de um endereço (Manual).
 */
export const updateAddressGeocoding = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: {
    addressId: string;
    latitude: number;
    longitude: number;
    status: 'completed' | 'failed' | 'manual';
    isManual?: boolean;
    reason?: string;
    context?: 'technician_base';
  }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "fix_geo");

    // Validação obrigatória de coordenadas (limites globais)
    if (
      !Number.isFinite(data.latitude) ||
      !Number.isFinite(data.longitude) ||
      data.latitude < -90 || data.latitude > 90 ||
      data.longitude < -180 || data.longitude > 180
    ) {
      return {
        success: false,
        reason: "INVALID_COORDS",
        message: "Coordenadas inválidas (latitude deve estar entre -90 e 90; longitude entre -180 e 180).",
      };
    }

    const { data: current } = await supabase
      .from("addresses")
      .select("latitude, longitude, manual_correction, city, state")
      .eq("id", data.addressId)
      .single();

    if (current?.manual_correction && !data.isManual) {
      return { success: false, message: "Endereço possui correção manual." };
    }

    // Validação de área operacional.
    // No contexto `technician_base`, quando o endereço não tem city/state,
    // dispensamos a validação por área (correção administrativa da base do técnico).
    if (data.isManual) {
      const isTechnicianBaseWithoutCityState =
        data.context === 'technician_base' && (!current?.city || !current?.state);
      if (!isTechnicianBaseWithoutCityState) {
        const areaCheck = await validateCoordAgainstArea(
          supabase,
          current?.city,
          current?.state,
          data.latitude,
          data.longitude,
        );
        if (!areaCheck.ok) {
          return { success: false, message: areaCheck.message, reason: areaCheck.reason };
        }
      }
    }

    // 1. UPDATE principal em public.addresses ANTES dos efeitos secundários.
    const geocodingStatus = data.isManual ? 'manual' : data.status;
    const manualCorrection = data.isManual || current?.manual_correction || false;

    const { data: updatedRow, error: updateError } = await supabase
      .from("addresses")
      .update({
        latitude: data.latitude,
        longitude: data.longitude,
        lat: data.latitude,
        lng: data.longitude,
        geocoding_status: geocodingStatus,
        manual_correction: manualCorrection,
        last_geocoded_at: new Date().toISOString(),
      })
      .eq("id", data.addressId)
      .select("id, latitude, longitude, lat, lng, geocoding_status, manual_correction, last_geocoded_at")
      .maybeSingle();

    // 2. Tratamento de erro no UPDATE principal. Sem linha confirmada, NÃO segue
    //    para efeitos secundários.
    let confirmedRow = updatedRow;
    if (updateError) {
      const msg = (updateError as any)?.message || String(updateError);
      const isUniqueConflict =
        msg.includes("duplicate key") || msg.includes("addresses_normalized_address_unique");
      if (isUniqueConflict) {
        console.warn("[updateAddressGeocoding] Conflito de unicidade em addresses:", msg);
        // Tentar resolver o conflito buscando a linha realmente persistida.
        const { data: reread } = await supabase
          .from("addresses")
          .select("id, latitude, longitude, lat, lng, geocoding_status, manual_correction, last_geocoded_at")
          .eq("id", data.addressId)
          .maybeSingle();
        if (!reread || reread.id !== data.addressId) {
          return {
            success: false,
            reason: "ADDRESS_NOT_UPDATED",
            message: "Nenhum endereço atualizado (conflito de unicidade não resolvido).",
          };
        }
        confirmedRow = reread;
      } else {
        throw updateError;
      }
    }

    // 3. Confirmar persistência: linha existe, id bate, coordenadas coincidem por tolerância.
    const TOL = 1e-6;
    const eq = (a: unknown, b: number) =>
      typeof a === 'number' || typeof a === 'string'
        ? Number.isFinite(Number(a)) && Math.abs(Number(a) - b) < TOL
        : false;

    if (
      !confirmedRow ||
      confirmedRow.id !== data.addressId ||
      !eq(confirmedRow.latitude, data.latitude) ||
      !eq(confirmedRow.longitude, data.longitude) ||
      !eq((confirmedRow as any).lat, data.latitude) ||
      !eq((confirmedRow as any).lng, data.longitude)
    ) {
      return {
        success: false,
        reason: "ADDRESS_NOT_UPDATED",
        message: "Nenhum endereço atualizado (id inexistente, bloqueado ou divergência de valores persistidos).",
      };
    }

    // 4. GEO principal confirmada. Executar efeitos secundários com isolamento.
    const warnings: string[] = [];

    if (data.isManual) {
      try {
        const { data: userData } = await supabase.auth.getUser();
        const { error: corrErr } = await supabase.from("address_corrections").insert({
          address_id: data.addressId,
          old_latitude: current?.latitude,
          old_longitude: current?.longitude,
          new_latitude: data.latitude,
          new_longitude: data.longitude,
          correction_reason: data.reason || "Correção manual de supervisor",
          corrected_by: userData.user?.id,
        });
        if (corrErr) throw corrErr;
      } catch (e: any) {
        console.warn("[updateAddressGeocoding] Falha ao registrar address_corrections:", e?.message || e);
        warnings.push("Não foi possível registrar o histórico de correção (address_corrections).");
      }

      try {
        const { error: rpcErr } = await supabase.rpc('backfill_address_coords_to_visits', {
          p_address_id: data.addressId,
          p_lat: data.latitude,
          p_lng: data.longitude,
        });
        if (rpcErr) throw rpcErr;
      } catch (e: any) {
        console.warn("[updateAddressGeocoding] Falha no backfill para visits:", e?.message || e);
        warnings.push("Não foi possível propagar a coordenada para as visitas (backfill).");
      }
    }

    try {
      const { error: opErr } = await supabase.from("operational_visits").update({
        snapshot_latitude: data.latitude,
        snapshot_longitude: data.longitude,
        geo_source: 'manual_correction_v5',
      }).eq("address_id", data.addressId);
      if (opErr) throw opErr;
    } catch (e: any) {
      console.warn("[updateAddressGeocoding] Falha ao atualizar operational_visits:", e?.message || e);
      warnings.push("Não foi possível atualizar as visitas operacionais vinculadas.");
    }

    return {
      success: true,
      addressId: data.addressId,
      latitude: Number(confirmedRow.latitude),
      longitude: Number(confirmedRow.longitude),
      geocodingStatus: confirmedRow.geocoding_status as string,
      manualCorrection: !!confirmedRow.manual_correction,
      ...(warnings.length > 0 ? { warnings } : {}),
    };
  });


export const setTechnicianBaseAddress = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { technicianId: string; addressId: string | null; reason: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const reason = (data.reason ?? "").trim();
    if (reason.length < 3 || reason.length > 500) {
      throw new Error("Motivo obrigatório (3 a 500 caracteres).");
    }
    const { error } = await supabase.rpc("rpc_technician_set_base_address_op", {
      _id: data.technicianId,
      _address_id: data.addressId as string,
      _reason: reason,
    });

    if (error) throw error;
    return { success: true };
  });


/**
 * Força a re-geocodificação de um endereço usando uma cidade específica.
 */
export const reGeocodeWithCity = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { addressId: string; city: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;

    // 1. Atualizar a cidade e resetar status
    const { error: updateErr } = await supabase
      .from("addresses")
      .update({
        city: data.city,
        geocoding_status: 'pending',
        retry_count: 0,
        manual_correction: false // Remove correção manual se estiver sendo forçado
      })
      .eq("id", data.addressId);

    if (updateErr) throw updateErr;

    // 2. Chamar o processamento normal
    // @ts-ignore
    return processPendingGeocoding({ data: { addressId: data.addressId }, context });
  });
/**
 * Tentativa automática extra de geocodificar visitas pendentes (sem GEO)
 * de um técnico/data. Usa o mesmo fluxo idempotente (getOrCreateAddress +
 * geocodeWithNominatim) e respeita normalização e área operacional.
 * NÃO altera normalized_address e NÃO cria duplicate key em addresses.
 */
export const retryGeocodePendingForTechnician = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { technicianId: string; date: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    await assertCanAct(supabase, userId, "retry_geocode");
    await assertCanSeeTechnician(supabase, userId, data.technicianId);



    const { data: visits, error } = await supabase
      .from("operational_visits")
      .select(`
        id, address_id, snapshot_latitude, snapshot_longitude,
        addresses ( id, latitude, longitude, geocoding_status )
      `)
      .eq("technician_id", data.technicianId)
      .eq("registration_date", data.date);

    if (error) throw error;

    // Coletar address_ids pendentes (visita sem snapshot e endereço sem coords válidas)
    const pendingAddressIds = new Set<string>();
    for (const v of visits || []) {
      const hasSnap = v.snapshot_latitude != null && v.snapshot_longitude != null;
      if (hasSnap) continue;
      const addr: any = v.addresses;
      const addrHasGeo = addr && addr.latitude != null && addr.longitude != null;
      if (addrHasGeo) continue;
      const id = addr?.id || v.address_id;
      if (id) pendingAddressIds.add(id);
    }

    let success = 0;
    let failed = 0;
    const total = pendingAddressIds.size;

    for (const addressId of pendingAddressIds) {
      try {
        // Resetar status para permitir nova tentativa (não toca em normalized_address)
        await supabase
          .from("addresses")
          .update({ geocoding_status: 'pending' })
          .eq("id", addressId)
          .in("geocoding_status", ['failed', 'pending']);

        // @ts-ignore - reaproveita o fluxo padrão de geocodificação
        const r: any = await processPendingGeocoding({ data: { addressId }, context });
        if (r?.success) success++;
        else failed++;
      } catch (e: any) {
        console.warn("[retryGeocodePendingForTechnician] Falha em", addressId, e?.message || e);
        failed++;
      }
    }

    return { attempted: total, success, failed };
  });
