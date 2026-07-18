import { useState, useEffect, useMemo } from "react";
import { supabase } from "@/integrations/supabase/client";
import { useServerFn } from "@tanstack/react-start";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { Separator } from "@/components/ui/separator";
import { Loader2, Search, MapPin, Plus, XCircle, CheckCircle2, AlertTriangle, RefreshCw } from "lucide-react";
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription, DialogFooter } from "@/components/ui/dialog";
import { Textarea } from "@/components/ui/textarea";
import {

  setTechnicianBaseAddress,
  updateAddressGeocoding,
  findOrCreateAddress,
  processPendingGeocoding,
} from "@/lib/api/geocoding.functions";
import { AppShell } from "@/components/AppShell";
import { BaseLocationMap } from "@/components/BaseLocationMap";
import { toast } from "sonner";
import { cn } from "@/lib/utils";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { can, isReadOnly, READ_ONLY_MESSAGE } from "@/lib/permissions";


type Address = {
  full_address: string | null;
  latitude: number | null;
  longitude: number | null;
  geocoding_status: string | null;
  updated_at?: string | null;
};

type Tech = {
  id: string;
  technician_name: string;
  base_address_id: string | null;
  addresses: Address | null;
};

type BaseStatus = "ok" | "sem-geo" | "sem-base";

function getStatus(t: Tech): BaseStatus {
  if (!t.base_address_id) return "sem-base";
  const a = t.addresses;
  const ok =
    a?.latitude != null &&
    a?.longitude != null &&
    (a?.geocoding_status === "completed" || a?.geocoding_status === "manual");
  return ok ? "ok" : "sem-geo";
}

const STATUS_META: Record<BaseStatus, { label: string; cls: string; icon: any }> = {
  ok: { label: "Base OK", cls: "bg-emerald-100 text-emerald-700 border-emerald-200", icon: CheckCircle2 },
  "sem-geo": { label: "Base sem GEO", cls: "bg-amber-100 text-amber-700 border-amber-200", icon: AlertTriangle },
  "sem-base": { label: "Sem base", cls: "bg-rose-100 text-rose-700 border-rose-200", icon: XCircle },
};

// Faixa operacional permitida para coordenadas manuais
const LAT_MIN = -1.7;
const LAT_MAX = -1.0;
const LNG_MIN = -48.8;
const LNG_MAX = -48.2;

export default function TechniciansBasePage() {
  const setBaseAddressFn = useServerFn(setTechnicianBaseAddress);
  const updateGeocodingFn = useServerFn(updateAddressGeocoding);
  const findOrCreateAddressFn = useServerFn(findOrCreateAddress);
  const processGeocodingFn = useServerFn(processPendingGeocoding);

  const { data: profile } = useCurrentProfile();
  const readOnly = isReadOnly(profile);
  const canEditBase = can(profile, "manage_base");

  const [loading, setLoading] = useState(true);

  const [techs, setTechs] = useState<Tech[]>([]);
  const [searchTerm, setSearchTerm] = useState("");
  const [selectedId, setSelectedId] = useState<string | null>(null);

  // Search master address
  const [addressSearch, setAddressSearch] = useState("");
  const [addresses, setAddresses] = useState<any[]>([]);
  const [loadingAddresses, setLoadingAddresses] = useState(false);

  // Manual form fields
  const [manualForm, setManualForm] = useState({
    logradouro: "",
    numero: "",
    bairro: "",
    cidade: "",
    uf: "",
    cep: "",
  });
  const [creatingAddress, setCreatingAddress] = useState(false);

  // Manual GEO
  const [manualGeoOpen, setManualGeoOpen] = useState(false);
  const [manualCoords, setManualCoords] = useState({ lat: "", lng: "", reason: "" });

  // Base-address reason dialog
  const [reasonOpen, setReasonOpen] = useState(false);
  const [reasonText, setReasonText] = useState("");
  const [pendingLink, setPendingLink] = useState<
    | { kind: "existing"; addressId: string }
    | { kind: "new" }
    | null
  >(null);
  const [submittingLink, setSubmittingLink] = useState(false);


  useEffect(() => {
    fetchTechnicians();
  }, []);

  async function fetchTechnicians() {
    setLoading(true);
    const { data, error } = await supabase
      .from("technicians")
      .select(
        "id, technician_name, base_address_id, addresses(full_address, latitude, longitude, geocoding_status, updated_at)"
      )
      .order("technician_name");
    if (error) toast.error("Erro ao buscar técnicos: " + error.message);
    else setTechs((data as any) || []);
    setLoading(false);
  }

  const filteredTechs = useMemo(
    () =>
      techs.filter((t) =>
        t.technician_name.toLowerCase().includes(searchTerm.toLowerCase())
      ),
    [techs, searchTerm]
  );

  const selectedTech = useMemo(
    () => techs.find((t) => t.id === selectedId) || null,
    [techs, selectedId]
  );
  const selectedStatus: BaseStatus | null = selectedTech ? getStatus(selectedTech) : null;

  async function searchAddresses(query: string) {
    if (query.length < 3) {
      setAddresses([]);
      return;
    }
    setLoadingAddresses(true);
    const { data } = await supabase
      .from("addresses")
      .select("id, full_address, latitude, longitude, geocoding_status")
      .ilike("full_address", `%${query}%`)
      .limit(6);
    setAddresses(data || []);
    setLoadingAddresses(false);
  }

  function buildManualAddress() {
    const { logradouro, numero, bairro, cidade, uf, cep } = manualForm;
    const parts = [
      [logradouro, numero].filter(Boolean).join(", "),
      bairro,
      [cidade, uf].filter(Boolean).join(" - "),
      cep,
    ].filter((p) => p && p.trim().length > 0);
    return parts.join(", ");
  }

  function handleLinkAddress(addressId: string) {
    if (!selectedTech) return;
    if (!canEditBase) { toast.error(READ_ONLY_MESSAGE); return; }
    setPendingLink({ kind: "existing", addressId });
    setReasonText("");
    setReasonOpen(true);
  }

  function handleCreateAndLink() {
    if (!selectedTech) return;
    if (!canEditBase) { toast.error(READ_ONLY_MESSAGE); return; }
    const fullAddress = buildManualAddress();
    if (!fullAddress) {
      toast.error("Preencha ao menos logradouro e cidade.");
      return;
    }
    setPendingLink({ kind: "new" });
    setReasonText("Cadastro inicial da base");
    setReasonOpen(true);
  }

  async function confirmReasonAndLink() {
    if (!selectedTech || !pendingLink) return;
    const reason = reasonText.trim();
    if (reason.length < 3 || reason.length > 500) {
      toast.error("Motivo deve ter entre 3 e 500 caracteres.");
      return;
    }
    setSubmittingLink(true);
    try {
      if (pendingLink.kind === "existing") {
        await setBaseAddressFn({
          data: { technicianId: selectedTech.id, addressId: pendingLink.addressId, reason },
        });
        toast.success("Endereço vinculado como base.");
        setAddressSearch("");
        setAddresses([]);
        await fetchTechnicians();
      } else {
        const fullAddress = buildManualAddress();
        setCreatingAddress(true);
        try {
          const result = await findOrCreateAddressFn({ data: { fullAddress } });
          if (result.reused) toast.info("Endereço já existia. Reutilizado.");
          await setBaseAddressFn({
            data: { technicianId: selectedTech.id, addressId: result.id, reason },
          });
          toast.success("Endereço vinculado. Tentando geocodificar...");
          let geoOk = false;
          try {
            const geoRes: any = await processGeocodingFn({ data: { addressId: result.id } });
            geoOk = !!geoRes?.success;
          } catch {
            /* ignore */
          }
          setManualForm({ logradouro: "", numero: "", bairro: "", cidade: "", uf: "", cep: "" });
          await fetchTechnicians();
          if (geoOk) {
            toast.success("Base OK — GEO encontrada.");
          } else {
            toast.warning("Sem GEO automática. Informe latitude/longitude manualmente.");
            setManualGeoOpen(true);
            setManualCoords({ lat: "", lng: "", reason: "Cadastro inicial da base" });
          }
        } finally {
          setCreatingAddress(false);
        }
      }
      setReasonOpen(false);
      setPendingLink(null);
      setReasonText("");
    } catch (err: any) {
      const msg = err?.message || String(err);
      if (msg.includes("duplicate key") || msg.includes("addresses_normalized_address_unique")) {
        toast.info("Endereço já existia. Reutilizado.");
      } else {
        toast.error("Erro: " + msg);
      }
    } finally {
      setSubmittingLink(false);
    }
  }

  function cancelReason() {
    if (submittingLink) return;
    setReasonOpen(false);
    setPendingLink(null);
    setReasonText("");
  }


  async function handleSaveManualGeo() {
    if (!selectedTech?.base_address_id) {
      toast.error("Vincule um endereço base primeiro.");
      return;
    }
    if (!canEditBase) { toast.error(READ_ONLY_MESSAGE); return; }

    const lat = parseFloat(manualCoords.lat);
    const lng = parseFloat(manualCoords.lng);
    if (Number.isNaN(lat) || Number.isNaN(lng)) {
      toast.error("Informe latitude e longitude.");
      return;
    }
    if (lat < LAT_MIN || lat > LAT_MAX) {
      toast.error(`Latitude fora da faixa operacional (${LAT_MIN} a ${LAT_MAX}).`);
      return;
    }
    if (lng < LNG_MIN || lng > LNG_MAX) {
      toast.error(`Longitude fora da faixa operacional (${LNG_MIN} a ${LNG_MAX}).`);
      return;
    }
    try {
      let result: any;
      try {
        result = await updateGeocodingFn({
          data: {
            addressId: selectedTech.base_address_id,
            latitude: lat,
            longitude: lng,
            status: "manual",
            isManual: true,
            reason: manualCoords.reason,
            context: "technician_base",
          },
        } as any);
      } catch (err: any) {
        toast.error("Erro: " + (err?.message ?? String(err)));
        return;
      }

      if (!result || result.success !== true) {
        toast.error(result?.message ?? "Não foi possível salvar a GEO manual.");
        return;
      }

      toast.success("GEO manual salva. Base OK.");
      if (Array.isArray(result.warnings) && result.warnings.length > 0) {
        toast.warning("GEO salva com avisos", {
          description: result.warnings.join(" • "),
        });
      }
      setManualGeoOpen(false);
      setManualCoords({ lat: "", lng: "", reason: "" });

      try {
        await fetchTechnicians();
      } catch (refetchErr: any) {
        toast.warning("GEO salva, mas a tela não pôde ser atualizada", {
          description: "Recarregue a página para ver os valores atualizados.",
        });
      }
    } catch (err: any) {
      toast.error("Erro: " + (err?.message ?? String(err)));
    }
  }


  return (
    <AppShell
      headerActions={
        <Button variant="ghost" size="sm" onClick={fetchTechnicians} disabled={loading}>
          <RefreshCw className={cn("h-4 w-4 mr-1.5", loading && "animate-spin")} />
          Atualizar
        </Button>
      }
    >
      <div className="px-6 py-6 space-y-6">
        <header>
          <p className="text-[11px] font-bold uppercase tracking-[0.06em] text-primary">Cadastros</p>
          <h1 className="mt-1 text-2xl font-semibold tracking-tight text-foreground">
            Cadastro de Base Operacional
          </h1>
          <p className="mt-1 text-sm text-muted-foreground">
            Vincule um endereço base aos técnicos e ajuste a coordenada quando necessário.
          </p>
        </header>

        {readOnly && (
          <div className="rounded-md border border-amber-300 bg-amber-50 px-3 py-2 text-sm text-amber-900">
            {READ_ONLY_MESSAGE}
          </div>
        )}



        <div className="grid grid-cols-1 lg:grid-cols-12 gap-6">
          {/* Coluna esquerda — Técnicos */}
          <Card className="lg:col-span-3 rounded-2xl">
            <CardHeader className="pb-3">
              <CardTitle className="text-base">Técnicos</CardTitle>
              <div className="relative mt-2">
                <Search className="absolute left-2.5 top-2.5 h-4 w-4 text-muted-foreground" />
                <Input
                  placeholder="Buscar técnico ou matrícula..."
                  className="pl-8 h-9"
                  value={searchTerm}
                  onChange={(e) => setSearchTerm(e.target.value)}
                />
              </div>
            </CardHeader>
            <CardContent className="p-2">
              {loading ? (
                <div className="flex justify-center p-8">
                  <Loader2 className="animate-spin h-5 w-5 text-muted-foreground" />
                </div>
              ) : (
                <ul className="space-y-1 max-h-[70vh] overflow-y-auto pr-1">
                  {filteredTechs.map((t) => {
                    const st = getStatus(t);
                    const meta = STATUS_META[st];
                    const Icon = meta.icon;
                    const active = selectedId === t.id;
                    return (
                      <li key={t.id}>
                        <button
                          onClick={() => {
                            setSelectedId(t.id);
                            setManualGeoOpen(false);
                          }}
                          className={cn(
                            "w-full text-left rounded-lg px-3 py-2 transition-colors border",
                            active
                              ? "bg-accent border-primary/40"
                              : "border-transparent hover:bg-muted/60"
                          )}
                        >
                          <div className="flex items-center justify-between gap-2">
                            <span className="text-sm font-medium truncate">
                              {t.technician_name}
                            </span>
                          </div>
                          <div className="mt-1 flex items-center gap-1.5">
                            <span
                              className={cn(
                                "inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full text-[10px] font-medium border",
                                meta.cls
                              )}
                            >
                              <Icon className="h-3 w-3" />
                              {meta.label}
                            </span>
                          </div>
                        </button>
                      </li>
                    );
                  })}
                  {filteredTechs.length === 0 && (
                    <li className="text-center text-xs text-muted-foreground py-6">
                      Nenhum técnico encontrado.
                    </li>
                  )}
                </ul>
              )}
            </CardContent>
          </Card>

          {/* Área central + direita */}
          <div className="lg:col-span-9 space-y-6">
            {!selectedTech ? (
              <Card className="rounded-2xl border-dashed">
                <CardContent className="py-16 flex flex-col items-center justify-center text-center">
                  <div className="h-12 w-12 rounded-full bg-muted flex items-center justify-center mb-3">
                    <MapPin className="h-5 w-5 text-muted-foreground" />
                  </div>
                  <p className="text-sm font-medium">Selecione um técnico</p>
                  <p className="text-xs text-muted-foreground mt-1">
                    Escolha um técnico na lista para gerenciar a base operacional.
                  </p>
                </CardContent>
              </Card>
            ) : (
              <>
                {/* Cabeçalho do técnico */}
                <div className="flex flex-wrap items-center gap-3 justify-between rounded-2xl border bg-card px-5 py-4">
                  <div>
                    <h2 className="text-lg font-semibold tracking-tight">
                      {selectedTech.technician_name}
                    </h2>
                    <div className="mt-1 flex items-center gap-3 text-xs text-muted-foreground">
                      {selectedStatus && (
                        <span
                          className={cn(
                            "inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-medium border",
                            STATUS_META[selectedStatus].cls
                          )}
                        >
                          {STATUS_META[selectedStatus].label}
                        </span>
                      )}
                      {selectedTech.addresses?.updated_at && (
                        <span>
                          Última atualização:{" "}
                          {new Date(selectedTech.addresses.updated_at).toLocaleDateString("pt-BR")}
                        </span>
                      )}
                    </div>
                  </div>
                  {selectedStatus !== "sem-base" && (
                    <Button
                      variant="outline"
                      size="sm"
                      onClick={() => {
                        const a = selectedTech.addresses;
                        setManualGeoOpen(true);
                        setManualCoords({
                          lat: a?.latitude?.toString() || "",
                          lng: a?.longitude?.toString() || "",
                          reason: "",
                        });
                      }}
                    >
                      Informar coordenada manual
                    </Button>
                  )}
                </div>

                <div className="grid grid-cols-1 xl:grid-cols-2 gap-6">
                  {/* Card central — Vincular Base */}
                  <Card className="rounded-2xl">
                    <CardHeader>
                      <CardTitle className="text-base">Vincular Base Operacional</CardTitle>
                      <CardDescription>
                        Busque no cadastro mestre ou cadastre um novo endereço.
                      </CardDescription>
                    </CardHeader>
                    <CardContent className="space-y-5">
                      {/* Busca no mestre */}
                      <div className="space-y-2">
                        <Label className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                          Buscar no Cadastro Mestre
                        </Label>
                        <div className="flex gap-2">
                          <Input
                            placeholder="Rua, Número..."
                            value={addressSearch}
                            onChange={(e) => setAddressSearch(e.target.value)}
                            onKeyDown={(e) =>
                              e.key === "Enter" && searchAddresses(addressSearch)
                            }
                          />
                          <Button
                            variant="secondary"
                            onClick={() => searchAddresses(addressSearch)}
                            disabled={loadingAddresses}
                          >
                            {loadingAddresses ? (
                              <Loader2 className="h-4 w-4 animate-spin" />
                            ) : (
                              "Consultar"
                            )}
                          </Button>
                        </div>
                        {addresses.length > 0 && (
                          <div className="space-y-1.5 mt-2 max-h-48 overflow-y-auto">
                            {addresses.map((addr) => (
                              <div
                                key={addr.id}
                                className="flex items-center justify-between p-2 rounded-lg border hover:bg-muted/50 gap-2"
                              >
                                <div className="flex items-center gap-2 min-w-0 flex-1">
                                  <MapPin className="h-3.5 w-3.5 text-muted-foreground shrink-0" />
                                  <span className="text-xs truncate" title={addr.full_address}>
                                    {addr.full_address}
                                  </span>
                                </div>
                                <Button
                                  size="sm"
                                  variant="outline"
                                  className="h-7 text-xs"
                                  disabled={!canEditBase}
                                  title={!canEditBase ? READ_ONLY_MESSAGE : undefined}
                                  onClick={() => handleLinkAddress(addr.id)}
                                >
                                  Vincular
                                </Button>

                              </div>
                            ))}
                          </div>
                        )}
                      </div>

                      <div className="relative">
                        <Separator />
                        <span className="absolute left-1/2 -translate-x-1/2 -top-2.5 bg-card px-2 text-[10px] uppercase tracking-wider text-muted-foreground">
                          ou insira manualmente
                        </span>
                      </div>

                      {/* Formulário manual */}
                      <div className="grid grid-cols-6 gap-3">
                        <div className="col-span-4 space-y-1">
                          <Label className="text-[11px]">Logradouro</Label>
                          <Input
                            value={manualForm.logradouro}
                            onChange={(e) =>
                              setManualForm((f) => ({ ...f, logradouro: e.target.value }))
                            }
                          />
                        </div>
                        <div className="col-span-2 space-y-1">
                          <Label className="text-[11px]">Nº</Label>
                          <Input
                            value={manualForm.numero}
                            onChange={(e) =>
                              setManualForm((f) => ({ ...f, numero: e.target.value }))
                            }
                          />
                        </div>
                        <div className="col-span-3 space-y-1">
                          <Label className="text-[11px]">Bairro</Label>
                          <Input
                            value={manualForm.bairro}
                            onChange={(e) =>
                              setManualForm((f) => ({ ...f, bairro: e.target.value }))
                            }
                          />
                        </div>
                        <div className="col-span-2 space-y-1">
                          <Label className="text-[11px]">Cidade</Label>
                          <Input
                            value={manualForm.cidade}
                            onChange={(e) =>
                              setManualForm((f) => ({ ...f, cidade: e.target.value }))
                            }
                          />
                        </div>
                        <div className="col-span-1 space-y-1">
                          <Label className="text-[11px]">UF</Label>
                          <Input
                            maxLength={2}
                            value={manualForm.uf}
                            onChange={(e) =>
                              setManualForm((f) => ({
                                ...f,
                                uf: e.target.value.toUpperCase(),
                              }))
                            }
                          />
                        </div>
                        <div className="col-span-2 space-y-1">
                          <Label className="text-[11px]">CEP</Label>
                          <Input
                            value={manualForm.cep}
                            onChange={(e) =>
                              setManualForm((f) => ({ ...f, cep: e.target.value }))
                            }
                          />
                        </div>
                      </div>

                      <Button
                        className="w-full"
                        onClick={handleCreateAndLink}
                        disabled={creatingAddress || !canEditBase}
                        title={!canEditBase ? READ_ONLY_MESSAGE : undefined}
                      >

                        {creatingAddress ? (
                          <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                        ) : (
                          <Plus className="mr-2 h-4 w-4" />
                        )}
                        Cadastrar, Vincular e Geocodificar
                      </Button>
                    </CardContent>
                  </Card>

                  {/* Card direita — Visualização Geográfica */}
                  <Card className="rounded-2xl">
                    <CardHeader>
                      <CardTitle className="text-base">Visualização Geográfica</CardTitle>
                      <CardDescription>
                        {selectedStatus === "ok"
                          ? "Localização atual da base operacional."
                          : selectedStatus === "sem-geo"
                          ? "Base vinculada, mas sem coordenada."
                          : "Nenhuma base vinculada."}
                      </CardDescription>
                    </CardHeader>
                    <CardContent className="space-y-3">
                      <BaseLocationMap
                        lat={selectedStatus === "ok" ? Number(selectedTech.addresses?.latitude) : null}
                        lng={selectedStatus === "ok" ? Number(selectedTech.addresses?.longitude) : null}
                        status={
                          selectedTech.addresses?.geocoding_status === "manual" ? "manual" : "auto"
                        }
                        height={300}
                      />

                      {selectedStatus === "ok" && selectedTech.addresses && (
                        <div className="text-xs space-y-1 rounded-lg bg-muted/50 p-3">
                          <p className="font-medium truncate" title={selectedTech.addresses.full_address || ""}>
                            {selectedTech.addresses.full_address}
                          </p>
                          <div className="flex gap-4 font-mono text-muted-foreground">
                            <span>LAT: {Number(selectedTech.addresses.latitude).toFixed(6)}</span>
                            <span>LNG: {Number(selectedTech.addresses.longitude).toFixed(6)}</span>
                          </div>
                          <p className="text-[10px] uppercase tracking-wide text-muted-foreground">
                            Origem:{" "}
                            {selectedTech.addresses.geocoding_status === "manual"
                              ? "Manual"
                              : "Automático"}
                          </p>
                        </div>
                      )}

                      {selectedStatus === "sem-geo" && (
                        <div className="rounded-lg bg-amber-50 border border-amber-200 p-3 text-xs text-amber-800">
                          {selectedTech.addresses?.full_address}
                          <div className="mt-2">
                            <Button
                              size="sm"
                              onClick={() => {
                                setManualGeoOpen(true);
                                setManualCoords({ lat: "", lng: "", reason: "" });
                              }}
                            >
                              Informar coordenada manual
                            </Button>
                          </div>
                        </div>
                      )}

                      {selectedStatus === "sem-base" && (
                        <p className="text-xs text-muted-foreground">
                          Use o card ao lado para vincular ou cadastrar um endereço base.
                        </p>
                      )}

                      {/* Painel de coordenada manual */}
                      {manualGeoOpen && selectedStatus !== "sem-base" && (
                        <div className="rounded-lg border border-dashed p-3 space-y-3 bg-muted/30">
                          <p className="text-xs font-semibold">Coordenada manual</p>
                          <div className="grid grid-cols-2 gap-2">
                            <div className="space-y-1">
                              <Label className="text-[10px]">Latitude</Label>
                              <Input
                                className="h-8 text-sm"
                                placeholder="-1.4500"
                                value={manualCoords.lat}
                                onChange={(e) =>
                                  setManualCoords((p) => ({ ...p, lat: e.target.value }))
                                }
                              />
                            </div>
                            <div className="space-y-1">
                              <Label className="text-[10px]">Longitude</Label>
                              <Input
                                className="h-8 text-sm"
                                placeholder="-48.5000"
                                value={manualCoords.lng}
                                onChange={(e) =>
                                  setManualCoords((p) => ({ ...p, lng: e.target.value }))
                                }
                              />
                            </div>
                          </div>
                          <div className="space-y-1">
                            <Label className="text-[10px]">Fonte / observação</Label>
                            <Input
                              className="h-8 text-sm"
                              placeholder="Ex: localização exata da portaria"
                              value={manualCoords.reason}
                              onChange={(e) =>
                                setManualCoords((p) => ({ ...p, reason: e.target.value }))
                              }
                            />
                          </div>
                          <div className="flex gap-2">
                            <Button size="sm" className="flex-1 h-8" onClick={handleSaveManualGeo} disabled={!canEditBase} title={!canEditBase ? READ_ONLY_MESSAGE : undefined}>
                              Salvar GEO manual
                            </Button>

                            <Button
                              size="sm"
                              variant="ghost"
                              className="h-8"
                              onClick={() => setManualGeoOpen(false)}
                            >
                              Cancelar
                            </Button>
                          </div>
                          <p className="text-[10px] text-muted-foreground">
                            Faixa permitida: LAT {LAT_MIN} a {LAT_MAX} • LNG {LNG_MIN} a {LNG_MAX}.
                          </p>
                        </div>
                      )}
                    </CardContent>
                  </Card>
                </div>
              </>
            )}
          </div>
        </div>
      </div>

      <Dialog open={reasonOpen} onOpenChange={(open) => (open ? setReasonOpen(true) : cancelReason())}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Motivo da alteração da base</DialogTitle>
            <DialogDescription>
              Informe o motivo (3 a 500 caracteres). O registro será auditado.
            </DialogDescription>
          </DialogHeader>
          <Textarea
            value={reasonText}
            onChange={(e) => setReasonText(e.target.value)}
            placeholder="Ex.: Transferência de base para nova unidade"
            rows={4}
            maxLength={500}
            disabled={submittingLink}
          />
          <p className="text-xs text-muted-foreground">
            {reasonText.trim().length}/500 caracteres
          </p>
          <DialogFooter>
            <Button variant="outline" onClick={cancelReason} disabled={submittingLink}>
              Cancelar
            </Button>
            <Button
              onClick={confirmReasonAndLink}
              disabled={submittingLink || reasonText.trim().length < 3}
            >
              {submittingLink ? (
                <>
                  <Loader2 className="h-4 w-4 mr-1.5 animate-spin" />
                  Salvando...
                </>
              ) : (
                "Confirmar"
              )}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </AppShell>
  );
}

