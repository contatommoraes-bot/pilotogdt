import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

/**
 * Função para buscar ou criar um endereço mestre (Master Address).
 * Garante a reutilização de endereços normalizados.
 */
export async function getOrCreateAddress(supabase: any, normalizedAddress: string, originalAddress: string) {
  // 1. Tentar encontrar o endereço mestre já existente
  const { data: existing, error: fetchErr } = await supabase
    .from("addresses")
    .select("id, latitude, longitude, geocoding_status, manual_correction")
    .eq("normalized_address", normalizedAddress)
    .maybeSingle();

  if (fetchErr) throw fetchErr;

  if (existing) {
    return existing;
  }

  // 2. Criar novo endereço se não existir
  const { data: inserted, error: insErr } = await supabase
    .from("addresses")
    .insert({
      normalized_address: normalizedAddress,
      original_address: originalAddress,
      geocoding_status: 'pending'
    })
    .select("id, latitude, longitude, geocoding_status, manual_correction")
    .single();

  if (insErr) throw insErr;
  return inserted;
}

/**
 * Função para atualizar a geocodificação de um endereço.
 * Respeita correções manuais (não sobrescreve se manual_correction for true).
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
  }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;

    // Buscar estado atual para auditoria
    const { data: current } = await supabase
      .from("addresses")
      .select("latitude, longitude, manual_correction")
      .eq("id", data.addressId)
      .single();

    if (current?.manual_correction && !data.isManual) {
      // Se for automático e houver correção manual, não atualiza
      return { success: false, message: "Endereço possui correção manual e não foi alterado." };
    }

    // Se for manual, registra auditoria
    if (data.isManual) {
      await supabase.from("address_corrections").insert({
        address_id: data.addressId,
        old_latitude: current?.latitude,
        old_longitude: current?.longitude,
        new_latitude: data.latitude,
        new_longitude: data.longitude,
        correction_reason: data.reason || "Correção manual de supervisor"
      });
    }

    const { error } = await supabase
      .from("addresses")
      .update({
        latitude: data.latitude,
        longitude: data.longitude,
        geocoding_status: data.isManual ? 'manual' : data.status,
        manual_correction: data.isManual || current?.manual_correction,
        last_geocoded_at: new Date().toISOString()
      })
      .eq("id", data.addressId);

    if (error) throw error;
    return { success: true };
  });

/**
 * Vincula o endereço base ao técnico.
 */
export const setTechnicianBaseAddress = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { technicianId: string; addressId: string }) => data)
  .handler(async ({ data, context }) => {
    const { supabase } = context;
    const { error } = await supabase
      .from("technicians")
      .update({ base_address_id: data.addressId })
      .eq("id", data.technicianId);
    
    if (error) throw error;
    return { success: true };
  });
