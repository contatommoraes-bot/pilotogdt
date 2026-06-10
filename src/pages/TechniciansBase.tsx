import { useState, useEffect } from "react";
import { supabase } from "@/integrations/supabase/client";
import { useServerFn } from "@tanstack/react-start";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Loader2, Search, MapPin, Plus } from "lucide-react";
import { setTechnicianBaseAddress, updateAddressGeocoding } from "@/lib/api/geocoding.functions";
import { toast } from "sonner";

export default function TechniciansBasePage() {
  const setBaseAddressFn = useServerFn(setTechnicianBaseAddress);
  const updateGeocodingFn = useServerFn(updateAddressGeocoding);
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
      const normalized = newAddress.toUpperCase().trim();
      const { data: addr, error } = await supabase
        .from("addresses")
        .insert({
          full_address: newAddress,
          normalized_address: normalized,
          geocoding_status: 'pending'
        })
        .select("id")
        .single();

      if (error) throw error;
      
      await handleLinkAddress(addr.id);
      setNewAddress("");
    } catch (err: any) {
      toast.error("Erro ao criar endereço: " + err.message);
    } finally {
      setCreatingAddress(false);
    }
  }

  const filteredTechs = techs.filter(t => 
    t.technician_name.toLowerCase().includes(searchTerm.toLowerCase())
  );

  return (
    <div className="container mx-auto py-10 px-4 space-y-8">
      <header className="space-y-2">
        <h1 className="text-3xl font-bold tracking-tight">Cadastro de Base Operacional</h1>
        <p className="text-muted-foreground">
          Vincule um endereço base aos técnicos para cálculo de rotas e auditoria.
        </p>
      </header>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-8">
        <Card>
          <CardHeader>
            <CardTitle>Técnicos Pendentes</CardTitle>
            <CardDescription>
              Lista de técnicos que ainda não possuem endereço base vinculado.
            </CardDescription>
            <div className="relative mt-2">
              <Search className="absolute left-2.5 top-2.5 h-4 w-4 text-muted-foreground" />
              <Input
                placeholder="Filtrar por nome..."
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
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Nome do Técnico</TableHead>
                    <TableHead className="text-right">Ação</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {filteredTechs.map((tech) => (
                    <TableRow key={tech.id} className={selectedTech?.id === tech.id ? "bg-accent" : ""}>
                      <TableCell className="font-medium">{tech.technician_name}</TableCell>
                      <TableCell className="text-right">
                        <Button variant="ghost" size="sm" onClick={() => setSelectedTech(tech)}>
                          Selecionar
                        </Button>
                      </TableCell>
                    </TableRow>
                  ))}
                  {filteredTechs.length === 0 && (
                    <TableRow>
                      <TableCell colSpan={2} className="text-center py-8 text-muted-foreground">
                        Nenhum técnico pendente encontrado.
                      </TableCell>
                    </TableRow>
                  )}
                </TableBody>
              </Table>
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
                  Cadastrar e Vincular como Base
                </Button>
              </div>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
  );
}
