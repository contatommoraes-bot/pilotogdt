import React, { useState, useEffect } from 'react';
import { runPhase5Test, Phase5TestReport } from '@/lib/api/phase5-test.functions';
import { updateAddressGeocoding, reGeocodeWithCity } from '@/lib/api/geocoding.functions';
import { useServerFn } from "@tanstack/react-start";
import { Phase5RouteMap } from '@/components/routing/Phase5RouteMap';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Alert, AlertDescription, AlertTitle } from '@/components/ui/alert';
import { Loader2, CheckCircle2, XCircle, MapPin, Navigation, AlertCircle, RefreshCw } from 'lucide-react';
import { supabase } from '@/integrations/supabase/client';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { GlobalNavigation } from '@/components/GlobalNavigation';
import { toast } from 'sonner';

export default function Phase5TestPage() {
  const [techId, setTechId] = useState('');
  const [date, setDate] = useState('');
  const [loading, setLoading] = useState(false);
  const [report, setReport] = useState<Phase5TestReport | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [technicians, setTechnicians] = useState<{ id: string; technician_name: string }[]>([]);
  const [loadingTechs, setLoadingTechs] = useState(true);
  const [editingAddress, setEditingAddress] = useState<any>(null);
  const [manualCoords, setManualCoords] = useState({ lat: "", lng: "", reason: "" });
  
  const updateGeocodingFn = useServerFn(updateAddressGeocoding);
  const reGeocodeWithCityFn = useServerFn(reGeocodeWithCity);

  const [auditStats, setAuditStats] = useState<any>(null);

  const fetchTechnicians = async () => {
    try {
      const { data, error } = await supabase
        .from('technicians')
        .select('id, technician_name')
        .order('technician_name');

      if (error) throw error;
      setTechnicians(data || []);
    } catch (err: any) {
      console.error('Error fetching technicians:', err);
    } finally {
      setLoadingTechs(false);
    }
  };

  const fetchAudit = async () => {
    const { data } = await supabase.rpc('get_global_audit_stats');
    if (data) setAuditStats(data);
  };

  useEffect(() => {
    fetchTechnicians();
    fetchAudit();
  }, []);

  const handleTest = async () => {
    if (!techId || !date) {
      setError('Selecione um técnico e uma data.');
      return;
    }

    setLoading(true);
    setError(null);
    setReport(null);

    try {
      const result = await runPhase5Test({ data: { technicianId: techId, date } });
      setReport(result);
    } catch (err: any) {
      setError(err.message || 'Erro inesperado ao executar o teste.');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div className="min-h-screen bg-background">
      <GlobalNavigation />
      <div className="container mx-auto py-10 px-4 space-y-8">
      <header className="space-y-2">
        <h1 className="text-3xl font-bold tracking-tight">Teste Operacional: Fase 5</h1>
        <p className="text-muted-foreground">
          Validação de Geocodificação (Nominatim) e Roteamento (OSRM).
        </p>
      </header>

      <Card>
        <CardHeader>
          <CardTitle>Configuração do Teste</CardTitle>
        </CardHeader>
        <CardContent className="flex flex-col md:flex-row gap-4">
          <div className="flex-1 space-y-2">
            <label className="text-sm font-medium">Técnico</label>
            <Select onValueChange={setTechId} value={techId} disabled={loadingTechs}>
              <SelectTrigger>
                <SelectValue placeholder={loadingTechs ? "Carregando técnicos..." : "Selecione o técnico"} />
              </SelectTrigger>
              <SelectContent>
                {technicians.map((tech) => (
                  <SelectItem key={tech.id} value={tech.id}>
                    {tech.technician_name}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="flex-1 space-y-2">
            <label className="text-sm font-medium">Data da Rota</label>
            <Input 
              type="date" 
              value={date}
              onChange={(e) => setDate(e.target.value)}
            />
          </div>
          <div className="flex items-end">
            <Button onClick={handleTest} disabled={loading} className="w-full md:w-auto">
              {loading ? <><Loader2 className="mr-2 h-4 w-4 animate-spin" /> Processando</> : 'Executar Fluxo'}
            </Button>
          </div>
        </CardContent>
      </Card>

      {auditStats && (
        <Card className="bg-slate-50 border-slate-200">
          <CardHeader className="py-3">
            <CardTitle className="text-sm flex items-center gap-2">
              <CheckCircle2 className="h-4 w-4 text-slate-500" />
              Auditoria Global de Dados
            </CardTitle>
          </CardHeader>
          <CardContent className="grid grid-cols-2 md:grid-cols-4 gap-4 pb-4">
            <div className="bg-white p-3 rounded border shadow-sm">
              <p className="text-[10px] text-muted-foreground uppercase font-bold">Técnicos s/ Base</p>
              <p className={`text-xl font-bold ${auditStats.technicians_no_base > 0 ? 'text-red-500' : 'text-green-600'}`}>
                {auditStats.technicians_no_base}
              </p>
            </div>
            <div className="bg-white p-3 rounded border shadow-sm">
              <p className="text-[10px] text-muted-foreground uppercase font-bold">Bases s/ Coordenada</p>
              <p className={`text-xl font-bold ${auditStats.technicians_base_no_geo > 0 ? 'text-amber-500' : 'text-green-600'}`}>
                {auditStats.technicians_base_no_geo}
              </p>
            </div>
            <div className="bg-white p-3 rounded border shadow-sm">
              <p className="text-[10px] text-muted-foreground uppercase font-bold">Visitas s/ Endereço</p>
              <p className={`text-xl font-bold ${auditStats.visits_no_address_id > 0 ? 'text-red-500' : 'text-green-600'}`}>
                {auditStats.visits_no_address_id}
              </p>
            </div>
            <div className="bg-white p-3 rounded border shadow-sm">
              <p className="text-[10px] text-muted-foreground uppercase font-bold">Visitas s/ Snapshot</p>
              <p className={`text-xl font-bold ${auditStats.visits_no_snapshot > 0 ? 'text-amber-500' : 'text-green-600'}`}>
                {auditStats.visits_no_snapshot}
              </p>
            </div>
            <div className="bg-white p-3 rounded border shadow-sm col-span-2 md:col-span-4 grid grid-cols-4 gap-2">
              <div className="text-center">
                <p className="text-[9px] text-muted-foreground uppercase">Pendentes</p>
                <p className="text-sm font-bold text-blue-500">{auditStats.addresses_pending}</p>
              </div>
              <div className="text-center">
                <p className="text-[9px] text-muted-foreground uppercase">Falhas</p>
                <p className="text-sm font-bold text-red-500">{auditStats.addresses_failed}</p>
              </div>
              <div className="text-center">
                <p className="text-[9px] text-muted-foreground uppercase">Manual</p>
                <p className="text-sm font-bold text-purple-500">{auditStats.addresses_manual}</p>
              </div>
              <div className="text-center">
                <p className="text-[9px] text-muted-foreground uppercase">Sucesso</p>
                <p className="text-sm font-bold text-green-500">{auditStats.addresses_completed}</p>
              </div>
            </div>
            <div className="col-span-2 md:col-span-4 flex justify-end">
               <Button 
                variant="outline" 
                size="sm" 
                className="h-8 text-xs"
                onClick={async () => {
                  const loadingToast = toast.loading("Executando backfill global...");
                  try {
                    const { data, error } = await supabase.rpc('execute_global_backfill');
                    if (error) throw error;
                    const result = data as any;
                    toast.success(`Backfill concluído! Raw: ${result.updated_raw_attendances}, Visits: ${result.updated_operational_visits}`);
                    fetchAudit();
                  } catch (err: any) {
                    toast.error("Erro no backfill: " + err.message);
                  } finally {
                    toast.dismiss(loadingToast);
                  }
                }}
               >
                 Re-executar Backfill Global
               </Button>
            </div>
          </CardContent>
        </Card>
      )}

      {error && (
        <Alert variant="destructive">
          <XCircle className="h-4 w-4" />
          <AlertTitle>Erro</AlertTitle>
          <AlertDescription>{error}</AlertDescription>
        </Alert>
      )}

      {report && (
        <div className="space-y-6">
          <Card>
            <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-2">
              <CardTitle className="text-sm font-medium">Visualização Geográfica da Rota</CardTitle>
              <Navigation className="h-4 w-4 text-muted-foreground" />
            </CardHeader>
            <CardContent>
              <Phase5RouteMap 
                points={report.routing.points} 
                geometry={report.routing.geometry} 
              />
            </CardContent>
          </Card>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
            <Card>
              <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-2">
                <CardTitle className="text-sm font-medium">Processamento de Endereços</CardTitle>
                <MapPin className="h-4 w-4 text-muted-foreground" />
              </CardHeader>
              <CardContent className="space-y-4">
                <div className="grid grid-cols-2 gap-4">
                  <div className="space-y-1">
                    <span className="text-2xl font-bold">{report.geocoding.total}</span>
                    <p className="text-xs text-muted-foreground uppercase">Total</p>
                  </div>
                  <div className="space-y-1">
                    <span className="text-2xl font-bold text-green-600">{report.geocoding.completed + report.geocoding.manual}</span>
                    <p className="text-xs text-muted-foreground uppercase">Sucesso</p>
                  </div>
                  <div className="space-y-1">
                    <span className="text-2xl font-bold text-red-600">{report.geocoding.failed}</span>
                    <p className="text-xs text-muted-foreground uppercase">Falhas</p>
                  </div>
                  <div className="space-y-1">
                    <span className="text-2xl font-bold text-amber-600">{report.geocoding.divergent}</span>
                    <p className="text-xs text-muted-foreground uppercase">Divergentes</p>
                  </div>
                  <div className="space-y-1">
                    <span className="text-2xl font-bold text-blue-600">{report.geocoding.manual}</span>
                    <p className="text-xs text-muted-foreground uppercase">Manual</p>
                  </div>
                </div>
                <div className="space-y-2 max-h-[600px] overflow-y-auto pt-2 border-t">
                  {report.geocoding.details.map((item, idx) => (
                    <div key={idx} className="flex flex-col gap-2 p-3 bg-muted rounded border border-border">
                      <div className="flex items-start justify-between">
                        <div className="min-w-0 flex-1">
                          <div className="flex items-center gap-2 mb-1">
                            <span className={`text-[10px] px-1.5 py-0.5 rounded font-bold uppercase ${item.type === 'base' ? 'bg-indigo-100 text-indigo-700' : 'bg-slate-100 text-slate-700'}`}>
                              {item.type === 'base' ? 'BASE' : 'VISITA'}
                            </span>
                            <span className={`text-[10px] px-1.5 py-0.5 rounded font-bold uppercase ${
                              item.status === 'completed' ? 'bg-green-100 text-green-700' : 
                              item.status === 'manual' ? 'bg-blue-100 text-blue-700' : 
                              'bg-red-100 text-red-700'
                            }`}>
                              {item.status}
                            </span>
                          </div>
                          <p className="text-xs font-medium truncate mb-1" title={item.address}>{item.address}</p>
                          <div className="flex flex-wrap gap-x-2 gap-y-1 mb-1">
                            {item.house_number && (
                              <span className="text-[9px] bg-amber-50 text-amber-700 px-1 border border-amber-200 rounded">
                                Nº {item.house_number}
                              </span>
                            )}
                            {item.neighborhood && (
                              <span className="text-[9px] bg-blue-50 text-blue-700 px-1 border border-blue-200 rounded">
                                Bairro: {item.neighborhood}
                              </span>
                            )}
                            {item.city && (
                              <span className="text-[9px] bg-purple-50 text-purple-700 px-1 border border-purple-200 rounded">
                                Excel: {item.city}
                              </span>
                            )}
                            {item.city_geocoded && (
                              <span className="text-[9px] bg-green-50 text-green-700 px-1 border border-green-200 rounded">
                                Geo: {item.city_geocoded}
                              </span>
                            )}
                          </div>
                          
                          {item.city && item.city_geocoded && item.city !== item.city_geocoded && (
                             <div className="mt-1 flex flex-col gap-2 bg-amber-50 p-2 rounded border border-amber-200 text-[10px] text-amber-700 font-bold">
                                <div className="flex items-center gap-2">
                                  <AlertCircle className="h-3 w-3" />
                                  <span>Cidade divergente!</span>
                                </div>
                                <Button 
                                  variant="outline" 
                                  size="sm" 
                                  className="h-7 text-[9px] bg-white w-full"
                                  onClick={async () => {
                                    if (!item.addressId || !item.city) return;
                                    const loadingToast = toast.loading("Re-geocodificando com cidade do Excel...");
                                    try {
                                      await reGeocodeWithCityFn({ data: { addressId: item.addressId, city: item.city } });
                                      toast.success("Geocodificação atualizada!");
                                      handleTest();
                                    } catch (err: any) {
                                      toast.error("Erro: " + err.message);
                                    } finally {
                                      toast.dismiss(loadingToast);
                                    }
                                  }}
                                >
                                  <RefreshCw className="h-3 w-3 mr-1" />
                                  Regeocodificar com {item.city}
                                </Button>
                             </div>
                          )}

                          {item.query_used && item.query_used !== item.address && (
                            <div className="mt-1 bg-slate-50 p-1.5 rounded border border-slate-100 space-y-1">
                              <p className="text-[10px] text-muted-foreground italic truncate" title={`Query Geocoding: ${item.query_used}`}>
                                Query GEO: {item.query_used}
                              </p>
                            </div>
                          )}

                          {item.coords && (
                            <p className="text-[10px] font-mono text-muted-foreground mt-1 flex items-center gap-1">
                              <Navigation className="h-2 w-2" />
                              {item.coords.lat.toFixed(6)}, {item.coords.lng.toFixed(6)}
                            </p>
                          )}
                          {item.error && (
                            <p className="text-[10px] text-red-500 italic mt-1">{item.error}</p>
                          )}
                        </div>
                        <div className="flex items-center gap-2">
                          {item.addressId && (
                            <Button 
                              variant="outline" 
                              size="sm" 
                              className="h-7 text-[10px] px-2"
                              onClick={() => {
                                setEditingAddress({ id: item.addressId, full_address: item.address });
                                setManualCoords({ 
                                  lat: item.coords?.lat?.toString() || "", 
                                  lng: item.coords?.lng?.toString() || "", 
                                  reason: "Correção manual via teste Fase 5" 
                                });
                              }}
                            >
                              Corrigir GEO
                            </Button>
                          )}
                          {item.status === 'completed' || item.status === 'manual' ? (
                            <CheckCircle2 className="h-4 w-4 text-green-500 shrink-0" />
                          ) : (
                            <XCircle className="h-4 w-4 text-red-500 shrink-0" />
                          )}
                        </div>

                      </div>
                    </div>
                  ))}
                </div>

                {editingAddress && (
                  <Card className="mt-4 bg-amber-50 border-amber-200 border-dashed">
                    <CardHeader className="py-2 px-3">
                      <CardTitle className="text-xs">Correção Manual de GEO</CardTitle>
                      <p className="text-[10px] text-muted-foreground truncate">{editingAddress.full_address}</p>
                    </CardHeader>
                    <CardContent className="space-y-3 py-2 px-3">
                      <div className="grid grid-cols-2 gap-2">
                        <div className="space-y-1">
                          <label className="text-[9px] font-bold uppercase">Latitude</label>
                          <Input 
                            className="h-7 text-xs"
                            value={manualCoords.lat}
                            onChange={(e) => setManualCoords(prev => ({ ...prev, lat: e.target.value }))}
                          />
                        </div>
                        <div className="space-y-1">
                          <label className="text-[9px] font-bold uppercase">Longitude</label>
                          <Input 
                            className="h-7 text-xs"
                            value={manualCoords.lng}
                            onChange={(e) => setManualCoords(prev => ({ ...prev, lng: e.target.value }))}
                          />
                        </div>
                      </div>
                      <div className="flex gap-2">
                        <Button 
                          size="sm" 
                          className="flex-1 h-7 text-[10px]" 
                          onClick={async () => {
                            if (!manualCoords.lat || !manualCoords.lng) return;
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
                              toast.success("Endereço atualizado! Execute o teste novamente.");
                              setEditingAddress(null);
                              handleTest();
                            } catch (err: any) {
                              toast.error("Erro: " + err.message);
                            }
                          }}
                        >
                          Salvar e Reprocessar
                        </Button>
                        <Button size="sm" variant="ghost" className="h-7 text-[10px]" onClick={() => setEditingAddress(null)}>Cancelar</Button>
                      </div>
                    </CardContent>
                  </Card>
                )}
              </CardContent>
            </Card>

            <Card>
              <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-2">
                <CardTitle className="text-sm font-medium">Sequência da Rota e KM</CardTitle>
                <Navigation className="h-4 w-4 text-muted-foreground" />
              </CardHeader>
              <CardContent className="space-y-4">
                <div className="flex items-center justify-between p-3 bg-slate-50 rounded-lg border">
                  <div className="space-y-1">
                     <p className="text-xs text-muted-foreground uppercase font-bold">KM Calculado (OSRM)</p>
                     <p className="text-2xl font-black text-slate-900">
                       {(report.routing.totalDistanceMeters / 1000).toFixed(2)} km
                     </p>
                  </div>
                  <div className={`px-3 py-1 rounded-full text-xs font-bold uppercase ${
                    report.routing.status === 'success' ? 'bg-green-100 text-green-700' :
                    report.routing.status === 'success_with_warnings' ? 'bg-amber-100 text-amber-700' :
                    report.routing.status === 'partial_success' ? 'bg-orange-100 text-orange-700' :
                    'bg-red-100 text-red-700'
                  }`}>
                    {report.routing.status === 'success' ? 'Sucesso Total' :
                     report.routing.status === 'success_with_warnings' ? 'Sucesso c/ Alertas' :
                     report.routing.status === 'partial_success' ? 'KM Parcial' : 'Falha na Rota'}
                  </div>
                </div>

                <div className="space-y-2 max-h-[500px] overflow-y-auto">
                  {report.routing.points.map((p, idx) => (
                    <div key={idx} className="flex gap-3 p-3 bg-white rounded border border-slate-100 shadow-sm">
                      <div className="flex flex-col items-center">
                         <div className={`w-6 h-6 rounded-full flex items-center justify-center text-[10px] font-bold ${
                           p.label.includes('BASE') ? 'bg-indigo-600 text-white' : 'bg-slate-200 text-slate-700'
                         }`}>
                           {idx + 1}
                         </div>
                         {idx < report.routing.points.length - 1 && <div className="w-0.5 h-full bg-slate-100 my-1" />}
                      </div>
                      <div className="flex-1 min-w-0">
                        <p className="text-xs font-bold truncate">{p.label}</p>
                        <p className="text-[10px] text-muted-foreground truncate mb-1">{p.address}</p>
                        <div className="flex items-center justify-between">
                          {p.lat && p.lng && p.lat !== 0 ? (
                             <p className="text-[9px] font-mono text-green-600">
                               {p.lat.toFixed(6)}, {p.lng.toFixed(6)}
                             </p>
                          ) : (
                            <p className="text-[9px] font-bold text-red-500">SEM COORDENADAS</p>
                          )}
                          
                          <div className="flex gap-1">
                            {p.city_excel && (
                              <span className="text-[8px] bg-slate-100 px-1 rounded">Ex: {p.city_excel}</span>
                            )}
                            {p.city_geocoded && (
                              <span className={`text-[8px] px-1 rounded ${p.city_excel !== p.city_geocoded ? 'bg-red-100 text-red-700' : 'bg-green-100 text-green-700'}`}>
                                Geo: {p.city_geocoded}
                              </span>
                            )}
                          </div>
                        </div>

                        {p.city_excel && p.city_geocoded && p.city_excel !== p.city_geocoded && (
                          <p className="text-[8px] font-bold text-amber-600 mt-1 flex items-center gap-1">
                            <AlertCircle className="h-2 w-2" />
                            Divergência de cidade detectada
                          </p>
                        )}
                        
                        {p.details && (
                          <div className="mt-2 p-2 bg-red-50 border border-red-100 rounded text-[9px] text-red-700 space-y-1">
                            <p><strong>Motivo:</strong> {p.details.reason}</p>
                            <Button 
                              variant="outline" 
                              size="sm" 
                              className="h-6 text-[9px] mt-1 bg-white"
                              onClick={() => {
                                setEditingAddress({ id: p.details.address_id, full_address: p.address });
                                setManualCoords({ lat: "", lng: "", reason: "Correção manual via auditoria de rota" });
                              }}
                            >
                              Corrigir GEO
                            </Button>
                          </div>
                        )}
                      </div>
                    </div>
                  ))}
                </div>

                <div className="pt-4 border-t grid grid-cols-2 gap-4 text-center">
                  <div className="space-y-1">
                     <p className="text-[10px] text-muted-foreground uppercase">Waypoints</p>
                     <p className="text-sm font-bold">{report.routing.waypointsCount}</p>
                  </div>
                  <div className="space-y-1">
                     <p className="text-[10px] text-muted-foreground uppercase">Visitas Incluídas</p>
                     <p className="text-sm font-bold">{report.routing.visitsIncluded} / {report.routing.visitsFound}</p>
                  </div>
                </div>
              </CardContent>
            </Card>
          </div>
        </div>
      )}
    </div>
    </div>
  );
}
