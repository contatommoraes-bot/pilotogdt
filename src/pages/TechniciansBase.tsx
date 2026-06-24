import { useState, useEffect } from "react";
import { supabase } from "@/integrations/supabase/client";
import { useServerFn } from "@tanstack/react-start";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Loader2, Search, MapPin, Plus, XCircle } from "lucide-react";
import { setTechnicianBaseAddress, updateAddressGeocoding, findOrCreateAddress, processPendingGeocoding } from "@/lib/api/geocoding.functions";
import { GlobalNavigation } from "@/components/GlobalNavigation";
import { toast } from "sonner";

export default function TechniciansBasePage() {
  const setBaseAddressFn = useServerFn(setTechnicianBaseAddress);
  const updateGeocodingFn = useServerFn(updateAddressGeocoding);
  const findOrCreateAddressFn = useServerFn(findOrCreateAddress);
  const processGeocodingFn = useServerFn(processPendingGeocoding);
  const [loading, setLoading] = useState(true);
  const [techs, setTechs] = useState<any[]>([]);
  const [searchTerm, setSearchTerm] = useState("");
  const [selectedTech, setSelectedTech] = useState<any>(null);
  const [addressSearch, setAddressSearch] = useState("");
  const [addresses, setAddresses] = useState<any[]>([]);
  const [loadingAddresses, setLoadingAddresses] = useState(false);
  const [newAddress, setNewAddress] = useState("");
  const [creatingAddress, setCreatingAddress] = useState(false);
  const [editingAddress, setEditingAddress] = useState<any>(null);
  const [manualCoords, setManualCoords] = useState({ lat: "", lng: "", reason: "" });

  useEffect(() => {
    fetchTechnicians();
  }, []);

  async function fetchTechnicians() {
    setLoading(true);
    const { data, error } = await supabase
      .from("technicians")
      .select("id, technician_name, base_address_id, addresses(full_address, latitude, longitude, geocoding_status)")
      .order("technician_name");

    if (error) {
      toast.error("Erro ao buscar técnicos: " + error.message);
    } else {
      setTechs(data || []);
    }
    setLoading(false);
  }

  async function searchAddresses(query: string) {
    if (query.length < 3) return;
    setLoadingAddresses(true);
    const { data, error } = await supabase
      .from("addresses")
      .select("id, full_address, normalized_address, latitude, longitude, geocoding_status")
      .ilike("full_address", `%${query}%`)
      .limit(5);

    if (!error) {
      setAddresses(data || []);
    }
    setLoadingAddresses(false);
  }

  async function handleManualCorrection() {
    if (!editingAddress || !manualCoords.lat || !manualCoords.lng) return;
    try {
      await updateGeocodingFn({ 
        data: { 
          addressId: editingAddress.id, 
          latitude: parseFloat(manualCoords.lat), 
          longitude: parseFloat(manualCoords.lng), 
          status: 'manual',
          isManual: true,
          reason: manualCoords.reason
        } 
      });
      toast.success("GEO atualizada manualmente com sucesso.");
      setEditingAddress(null);
      setManualCoords({ lat: "", lng: "", reason: "" });
      if (addressSearch) searchAddresses(addressSearch);
      fetchTechnicians();
    } catch (err: any) {
      toast.error("Erro ao atualizar: " + err.message);
    }
  }

  async function handleLinkAddress(addressId: string) {
    if (!selectedTech) return;
    try {
      await setBaseAddressFn({ data: { technicianId: selectedTech.id, addressId } });
      toast.success("Endereço base vinculado ao técnico.");
      setSelectedTech(null);
      setAddressSearch("");
      setAddresses([]);
      fetchTechnicians();
    } catch (err: any) {
      toast.error("Erro ao vincular: " + err.message);
    }
  }

  async function handleCreateAndLink() {
    if (!selectedTech || !newAddress) return;
    setCreatingAddress(true);
    try {
      const result = await findOrCreateAddressFn({ data: { fullAddress: newAddress } });
      if (result.reused) {
        toast.info("Endereço já existia no cadastro. O sistema reutilizou o registro existente.");
      }
      // Vincula a base
      await setBaseAddressFn({ data: { technicianId: selectedTech.id, addressId: result.id } });
      toast.success("Endereço vinculado como base. Tentando geocodificar...");

      // Tenta geocodificar automaticamente
      let geoOk = false;
      try {
        const geoRes: any = await processGeocodingFn({ data: { addressId: result.id } });
        geoOk = !!geoRes?.success;
      } catch (geoErr: any) {
        console.warn("Falha na geocodificação automática:", geoErr?.message || geoErr);
      }

      setNewAddress("");
      await fetchTechnicians();

      if (geoOk) {
        toast.success("Base OK — GEO encontrada automaticamente.");
        setSelectedTech(null);
      } else {
        toast.warning("Endereço vinculado, mas sem GEO. Informe latitude/longitude para concluir a base.");
        // Abre imediatamente o painel de correção manual para o endereço recém-vinculado
        setEditingAddress({ id: result.id, full_address: newAddress });
        setManualCoords({ lat: "", lng: "", reason: "Cadastro inicial da base" });
      }
    } catch (err: any) {
      const msg = err?.message || String(err);
      if (msg.includes("duplicate key") || msg.includes("addresses_normalized_address_unique")) {
        toast.info("Endereço já existia no cadastro. O sistema reutilizou o registro existente.");
      } else {
        toast.error("Erro ao criar endereço: " + msg);
      }
    } finally {
      setCreatingAddress(false);
    }
  }


  const filteredTechs = techs.filter(t => 
    t.technician_name.toLowerCase().includes(searchTerm.toLowerCase())
  );

  return (
    <div className="min-h-screen bg-background font-sans">
      <GlobalNavigation />
      <div className="container mx-auto py-8 px-6 space-y-6">
      <header>
        <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
          Cadastros
        </p>
        <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
          Cadastro de Base Operacional
        </h1>
        <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
          Vincule um endereço base aos técnicos para cálculo de rotas e auditoria.
        </p>
      </header>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-8">
        <Card>
          <CardHeader>
            <CardTitle>Técnicos e Bases</CardTitle>
            <CardDescription>
              Gerencie os endereços base e a geocodificação dos técnicos.
            </CardDescription>
            <div className="relative mt-2">
              <Search className="absolute left-2.5 top-2.5 h-4 w-4 text-muted-foreground" />
              <Input
                placeholder="Pesquisar técnico por nome..."
                className="pl-8"
                value={searchTerm}
                onChange={(e) => setSearchTerm(e.target.value)}
              />
            </div>
          </CardHeader>
          <CardContent>
            {loading ? (
              <div className="flex justify-center p-8"><Loader2 className="animate-spin" /></div>
            ) : (
              <div className="space-y-4 max-h-[600px] overflow-y-auto pr-2">
                {filteredTechs.map((tech) => (
                  <div 
                    key={tech.id} 
                    className={`p-4 border rounded-lg space-y-3 transition-colors ${selectedTech?.id === tech.id ? "bg-accent border-primary" : "hover:bg-muted/50"}`}
                  >
                    <div className="flex items-center justify-between">
                      <h3 className="font-bold">{tech.technician_name}</h3>
                      <Button variant="ghost" size="sm" onClick={() => setSelectedTech(tech)}>
                        {tech.base_address_id ? 'Gerenciar Base' : 'Vincular Base'}
                      </Button>
                    </div>
                    
                    {tech.base_address_id ? (
                      <div className="space-y-2">
                        <div className="flex items-start gap-2">
                          <MapPin className="h-4 w-4 text-muted-foreground shrink-0 mt-0.5" />
                          <span className="text-sm text-muted-foreground line-clamp-2" title={tech.addresses?.full_address}>
                            {tech.addresses?.full_address}
                          </span>
                        </div>
                        {(() => {
                          const a = tech.addresses;
                          const hasGeo = a?.latitude != null && a?.longitude != null && (a?.geocoding_status === 'completed' || a?.geocoding_status === 'manual');
                          return (
                        <div className="flex flex-wrap gap-3 text-[10px] items-center">
                          <span className={`px-1.5 py-0.5 rounded uppercase font-bold ${
                            hasGeo && a?.geocoding_status === 'manual' ? 'bg-blue-100 text-blue-700' :
                            hasGeo ? 'bg-green-100 text-green-700' :
                            a?.geocoding_status === 'failed' ? 'bg-red-100 text-red-700' :
                            'bg-amber-100 text-amber-700'
                          }`}>
                            {hasGeo ? `Base OK (${a?.geocoding_status})` : `Base sem GEO (${a?.geocoding_status || 'pendente'})`}
                          </span>
                          <span className="text-muted-foreground">LAT: {a?.latitude != null ? Number(a.latitude).toFixed(6) : '---'}</span>
                          <span className="text-muted-foreground">LNG: {a?.longitude != null ? Number(a.longitude).toFixed(6) : '---'}</span>
                          
                          <div className="flex gap-2 ml-auto">
                            <Button 
                              variant="outline" 
                              size="sm" 
                              className="h-6 text-[10px]"
                              onClick={() => {
                                setEditingAddress({ id: tech.base_address_id, full_address: tech.addresses?.full_address });
                                setManualCoords({ 
                                  lat: tech.addresses?.latitude?.toString() || "", 
                                  lng: tech.addresses?.longitude?.toString() || "", 
                                  reason: "" 
                                });
                              }}
                            >
                              Corrigir GEO
                            </Button>
                          </div>
                        </div>
                          );
                        })()}
                      </div>
                    ) : (
                      <p className="text-xs text-amber-600 bg-amber-50 p-2 rounded flex items-center gap-2">
                        <XCircle className="h-3 w-3" /> Sem endereço base vinculado
                      </p>
                    )}
                  </div>
                ))}
                {filteredTechs.length === 0 && (
                  <div className="text-center py-8 text-muted-foreground">
                    Nenhum técnico encontrado.
                  </div>
                )}
              </div>
            )}
          </CardContent>
        </Card>

        {selectedTech && (
          <Card className="border-primary">
            <CardHeader>
              <CardTitle>Vincular Base: {selectedTech.technician_name}</CardTitle>
              <CardDescription>
                Busque um endereço existente no mestre ou cadastre um novo.
              </CardDescription>
            </CardHeader>
            <CardContent className="space-y-6">
              <div className="space-y-2">
                <Label>Buscar no Cadastro Mestre</Label>
                <div className="flex gap-2">
                  <Input 
                    placeholder="Rua, Número, Cidade..." 
                    value={addressSearch}
                    onChange={(e) => {
                      setAddressSearch(e.target.value);
                      searchAddresses(e.target.value);
                    }}
                  />
                </div>
                {loadingAddresses && <div className="text-xs text-muted-foreground animate-pulse">Buscando...</div>}
                <div className="space-y-2 mt-2">
                  {addresses.map((addr) => (
                    <div 
                      key={addr.id} 
                      className="flex flex-col p-3 border rounded-lg hover:bg-accent cursor-default group space-y-2"
                    >
                      <div className="flex items-center justify-between">
                        <div className="flex items-center gap-2 overflow-hidden flex-1">
                          <MapPin className="h-4 w-4 text-muted-foreground shrink-0" />
                          <span className="text-sm truncate" title={addr.full_address}>{addr.full_address}</span>
                        </div>
                        <div className="flex gap-2 shrink-0">
                          <Button 
                            variant="secondary" 
                            size="sm" 
                            onClick={() => {
                              setEditingAddress(addr);
                              setManualCoords({ 
                                lat: addr.latitude?.toString() || "", 
                                lng: addr.longitude?.toString() || "", 
                                reason: "" 
                              });
                            }}
                          >
                            GEO
                          </Button>
                          <Button variant="outline" size="sm" onClick={() => handleLinkAddress(addr.id)}>
                            Vincular
                          </Button>
                        </div>
                      </div>
                      <div className="flex gap-4 text-[10px] text-muted-foreground">
                        <span>LAT: {addr.latitude || "---"}</span>
                        <span>LNG: {addr.longitude || "---"}</span>
                        <span className={`uppercase ${addr.geocoding_status === 'failed' ? 'text-red-500' : addr.geocoding_status === 'manual' ? 'text-blue-500' : 'text-green-500'}`}>
                          {addr.geocoding_status}
                        </span>
                      </div>
                    </div>
                  ))}
                </div>
              </div>

              {editingAddress && (
                <Card className="bg-muted/50 border-dashed">
                  <CardHeader className="py-3">
                    <CardTitle className="text-sm">Correção Manual de GEO</CardTitle>
                    <CardDescription className="text-xs">{editingAddress.full_address}</CardDescription>
                  </CardHeader>
                  <CardContent className="space-y-3 py-3">
                    <div className="grid grid-cols-2 gap-2">
                      <div className="space-y-1">
                        <Label className="text-[10px]">Latitude</Label>
                        <Input 
                          size={1}
                          className="h-8 text-sm"
                          value={manualCoords.lat}
                          onChange={(e) => setManualCoords(prev => ({ ...prev, lat: e.target.value }))}
                        />
                      </div>
                      <div className="space-y-1">
                        <Label className="text-[10px]">Longitude</Label>
                        <Input 
                          size={1}
                          className="h-8 text-sm"
                          value={manualCoords.lng}
                          onChange={(e) => setManualCoords(prev => ({ ...prev, lng: e.target.value }))}
                        />
                      </div>
                    </div>
                    <div className="space-y-1">
                      <Label className="text-[10px]">Motivo</Label>
                      <Input 
                        className="h-8 text-sm"
                        placeholder="Ex: Localização exata da portaria"
                        value={manualCoords.reason}
                        onChange={(e) => setManualCoords(prev => ({ ...prev, reason: e.target.value }))}
                      />
                    </div>
                    <div className="flex gap-2">
                      <Button size="sm" className="flex-1 h-8" onClick={handleManualCorrection}>Salvar GEO</Button>
                      <Button size="sm" variant="ghost" className="h-8" onClick={() => setEditingAddress(null)}>Cancelar</Button>
                    </div>
                  </CardContent>
                </Card>
              )}

              <div className="relative">
                <div className="absolute inset-0 flex items-center">
                  <span className="w-full border-t" />
                </div>
                <div className="relative flex justify-center text-xs uppercase">
                  <span className="bg-background px-2 text-muted-foreground">Ou cadastre um novo</span>
                </div>
              </div>

              <div className="space-y-4">
                <div className="space-y-2">
                  <Label htmlFor="new-address">Endereço Completo</Label>
                  <Input 
                    id="new-address" 
                    placeholder="Ex: Av. Paulista, 1000, São Paulo - SP" 
                    value={newAddress}
                    onChange={(e) => setNewAddress(e.target.value)}
                  />
                </div>
                <Button 
                  className="w-full" 
                  onClick={handleCreateAndLink} 
                  disabled={!newAddress || creatingAddress}
                >
                  {creatingAddress ? <Loader2 className="mr-2 h-4 w-4 animate-spin" /> : <Plus className="mr-2 h-4 w-4" />}
                  Cadastrar, vincular e tentar geocodificar
                </Button>
              </div>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
    </div>
  );
}
