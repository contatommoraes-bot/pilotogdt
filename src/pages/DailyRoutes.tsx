import React, { useState, useEffect } from 'react';
import { useServerFn } from "@tanstack/react-start";
import { 
  listDailyRoutes, 
  getRouteDetails, 
  approveRoute, 
  excludeWaypoint, 
  reorderWaypoints,
  updateWaypointGeo,
  addManualStop,
  reopenRoute
} from '@/lib/api/daily-routes.functions';

import { runPhase5Test } from '@/lib/api/phase5-test.functions';
import { calculateRouteKM } from '@/lib/api/routing.functions';
import { updateAddressGeocoding, reGeocodeWithCity } from '@/lib/api/geocoding.functions';
import { Phase5RouteMap } from '@/components/routing/Phase5RouteMap';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { 
  Table, 
  TableBody, 
  TableCell, 
  TableHead, 
  TableHeader, 
  TableRow 
} from '@/components/ui/table';
import { 
  Loader2, 
  MapPin, 
  Navigation, 
  CheckCircle2, 
  AlertCircle, 
  Clock, 
  ChevronRight,
  Filter,
  RefreshCw,
  Lock,
  CheckCircle,
  XCircle,
  MoreVertical,
  Trash2,
  Edit2,
  ArrowUp,
  ArrowDown,
  PlusCircle,
  Undo2,
  Save,
  X
} from 'lucide-react';

import { Badge } from '@/components/ui/badge';
import { 
  Dialog, 
  DialogContent, 
  DialogHeader, 
  DialogTitle, 
  DialogFooter,
  DialogDescription
} from '@/components/ui/dialog';
import { toast } from 'sonner';
import { format } from 'date-fns';
import { ptBR } from 'date-fns/locale';

export default function DailyRoutesPage() {
  const [date, setDate] = useState(format(new Date(), 'yyyy-MM-dd'));
  const [loading, setLoading] = useState(false);
  const [routes, setRoutes] = useState<any[]>([]);
  const [selectedRoute, setSelectedRoute] = useState<any>(null);
  const [routeDetails, setRouteDetails] = useState<any>(null);
  const [loadingDetails, setLoadingDetails] = useState(false);
  
  // Edit State
  const [isEditing, setIsEditing] = useState(false);
  const [geoModalOpen, setGeoModalOpen] = useState(false);
  const [selectedWaypoint, setSelectedWaypoint] = useState<any>(null);
  const [newLat, setNewLat] = useState("");
  const [newLng, setNewLng] = useState("");
  const [correctionReason, setCorrectionReason] = useState("");
  
  const [stopModalOpen, setStopModalOpen] = useState(false);
  const [stopType, setStopType] = useState("APOIO_A_OUTRO_TECNICO");
  const [stopAddress, setStopAddress] = useState("");
  const [stopLat, setStopLat] = useState("");
  const [stopLng, setStopLng] = useState("");
  const [stopNotes, setStopNotes] = useState("");
  
  const [reopenModalOpen, setReopenModalOpen] = useState(false);
  const [reopenReason, setReopenReason] = useState("");

  // APIs
  const listRoutesFn = useServerFn(listDailyRoutes);
  const getDetailsFn = useServerFn(getRouteDetails);
  const runProcessFn = useServerFn(runPhase5Test);
  const approveFn = useServerFn(approveRoute);
  const excludeWpFn = useServerFn(excludeWaypoint);
  const reorderWpFn = useServerFn(reorderWaypoints);
  const updateWpGeoFn = useServerFn(updateWaypointGeo);
  const addStopFn = useServerFn(addManualStop);
  const reopenFn = useServerFn(reopenRoute);
  const calculateKmFn = useServerFn(calculateRouteKM);
  const updateGeoFn = useServerFn(updateAddressGeocoding);
  const reGeocodeFn = useServerFn(reGeocodeWithCity);


  const fetchRoutes = async () => {
    setLoading(true);
    try {
      const data = await listRoutesFn({ data: { date } });
      setRoutes(data);
    } catch (err: any) {
      toast.error("Erro ao carregar rotas: " + err.message);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    fetchRoutes();
  }, [date]);

  const handleOpenRoute = async (routeId: string | null, technicianId: string) => {
    if (!routeId) {
      // Processar rota se não existir
      const loadingToast = toast.loading("Processando rota pela primeira vez...");
      try {
        const result = await runProcessFn({ data: { technicianId, date } });
        if (result.routeId) {
          await handleOpenRoute(result.routeId, technicianId);
          fetchRoutes();
        }
      } catch (err: any) {
        toast.error("Erro ao processar: " + err.message);
      } finally {
        toast.dismiss(loadingToast);
      }
      return;
    }

    setLoadingDetails(true);
    setSelectedRoute(routeId);
    try {
      const details = await getDetailsFn({ data: { routeId } });
      setRouteDetails(details);
    } catch (err: any) {
      toast.error("Erro ao carregar detalhes: " + err.message);
    } finally {
      setLoadingDetails(false);
    }
  };

  const handleRecalculate = async () => {
    if (!selectedRoute) return;
    const loadingToast = toast.loading("Recalculando KM via OSRM...");
    try {
      // Primeiro executamos o runPhase5Test para garantir que os waypoints estão sincronizados
      const techId = routeDetails.route.technician_id;
      await runProcessFn({ data: { technicianId: techId, date } });
      
      // Depois calculamos o KM
      const result = await calculateKmFn({ data: { routeId: selectedRoute } });
      if (result.success) {
        toast.success("Rota recalculada com sucesso!");
        handleOpenRoute(selectedRoute, techId);
        fetchRoutes();
      } else {
        toast.error("Erro: " + result.message);
      }
    } catch (err: any) {
      toast.error("Erro no recálculo: " + err.message);
    } finally {
      toast.dismiss(loadingToast);
    }
  };

  const handleApprove = async () => {
    if (!selectedRoute) return;
    try {
      await approveFn({ data: { routeId: selectedRoute } });
      toast.success("Rota aprovada e bloqueada!");
      fetchRoutes();
      handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
    } catch (err: any) {
      toast.error("Erro ao aprovar: " + err.message);
    }
  };

  const getStatusBadge = (status: string, hasFailures?: boolean, hasWarnings?: boolean) => {
    if (status === 'LOCKED') return <Badge className="bg-slate-500"><Lock className="w-3 h-3 mr-1" /> Bloqueada</Badge>;
    if (status === 'CALCULATED') {
      if (hasFailures) return <Badge className="bg-orange-500"><AlertCircle className="w-3 h-3 mr-1" /> Sucesso Parcial</Badge>;
      if (hasWarnings) return <Badge className="bg-amber-500"><AlertCircle className="w-3 h-3 mr-1" /> Sucesso c/ Alertas</Badge>;
      return <Badge className="bg-green-500"><CheckCircle className="w-3 h-3 mr-1" /> Sucesso</Badge>;
    }
    switch (status) {
      case 'READY_FOR_CALCULATION': return <Badge variant="outline" className="text-blue-500 border-blue-500">Pronta para Cálculo</Badge>;
      case 'DRAFT': return <Badge variant="outline">Rascunho</Badge>;
      case 'PENDING': return <Badge variant="outline" className="text-amber-500 border-amber-500">Pendente GEO</Badge>;
      case 'NO_VISITS': return <Badge variant="outline" className="text-slate-400 border-slate-300">Sem Visitas</Badge>;
      default: return <Badge variant="secondary">{status}</Badge>;
    }
  };


  const getGeoStatusIcon = (status: string) => {
    if (status === 'completed' || status === 'manual') return <CheckCircle2 className="w-4 h-4 text-green-500" />;
    if (status === 'GEO_SUSPEITA') return <AlertCircle className="w-4 h-4 text-amber-500" />;
    return <XCircle className="w-4 h-4 text-red-500" />;
  };

  return (
    <div className="container mx-auto py-6 px-4 space-y-6">
      <header className="flex flex-col md:flex-row md:items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold tracking-tight">Rotas do Dia</h1>
          <p className="text-muted-foreground">Gestão operacional de deslocamentos e auditoria de KM.</p>
        </div>
        <div className="flex items-center gap-2">
          <Input 
            type="date" 
            className="w-auto" 
            value={date} 
            onChange={(e) => setDate(e.target.value)} 
          />
          <Button variant="outline" size="icon" onClick={fetchRoutes} disabled={loading}>
            <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
          </Button>
        </div>
      </header>

      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        {/* Lista de Rotas */}
        <Card className="lg:col-span-1 h-fit">
          <CardHeader className="pb-3">
            <CardTitle className="text-lg flex items-center gap-2">
              <Filter className="w-4 h-4" /> Filtros e Técnicos
            </CardTitle>
          </CardHeader>
          <CardContent className="p-0">
            <div className="max-h-[700px] overflow-y-auto">
              <Table>
                <TableHeader className="bg-slate-50">
                  <TableRow>
                    <TableHead className="text-xs uppercase font-bold">Técnico</TableHead>
                    <TableHead className="text-xs uppercase font-bold">Status</TableHead>
                    <TableHead className="text-right"></TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {routes.length === 0 && !loading && (
                    <TableRow>
                      <TableCell colSpan={3} className="text-center py-10 text-muted-foreground">
                        Nenhuma visita ou rota encontrada nesta data.
                      </TableCell>
                    </TableRow>
                  )}
                  {routes.map((r) => (
                    <TableRow 
                      key={r.technician_id} 
                      className={`cursor-pointer hover:bg-slate-50 ${selectedRoute === r.route_id ? 'bg-blue-50 border-l-4 border-l-blue-500' : ''}`}
                      onClick={() => handleOpenRoute(r.route_id, r.technician_id)}
                    >
                      <TableCell>
                        <div className="font-medium text-sm">{r.technician_name}</div>
                        <div className="text-[10px] text-muted-foreground flex items-center gap-1">
                          <MapPin className="w-3 h-3" /> {r.city || 'Belém/Ananindeua'}
                        </div>
                      </TableCell>
                      <TableCell>
                        {getStatusBadge(r.status, r.has_geocoding_failures, r.has_geocoding_warnings)}
                      </TableCell>
                      <TableCell className="text-right">
                        <ChevronRight className="w-4 h-4 text-slate-400" />
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </div>
          </CardContent>
        </Card>

        {/* Detalhe da Rota */}
        <div className="lg:col-span-2 space-y-6">
          {!routeDetails ? (
            <Card className="h-[400px] flex items-center justify-center border-dashed">
              <div className="text-center space-y-2">
                <Navigation className="w-12 h-12 text-slate-200 mx-auto" />
                <p className="text-muted-foreground">Selecione um técnico para visualizar os detalhes da rota.</p>
              </div>
            </Card>
          ) : (
            <>
              {/* Mapa */}
              <Card>
                <CardHeader className="py-3 flex flex-row items-center justify-between">
                  <CardTitle className="text-sm font-medium flex items-center gap-2">
                    <Navigation className="w-4 h-4" /> Mapa da Rota - {routeDetails.route.technicians.technician_name}
                  </CardTitle>
                  <div className="flex items-center gap-2">
                     <Badge variant="secondary" className="text-xs">
                       {routeDetails.route.total_km?.toFixed(2) || 0} KM
                     </Badge>
                     {routeDetails.route.status !== 'LOCKED' && (
                       <Button size="sm" variant="outline" className="h-8 text-xs" onClick={handleRecalculate}>
                         <RefreshCw className="w-3 h-3 mr-1" /> Recalcular
                       </Button>
                     )}
                  </div>
                </CardHeader>
                <CardContent className="p-0">
                  <Phase5RouteMap 
                    points={routeDetails.waypoints.map((wp: any) => ({
                      lat: wp.snapshot_latitude,
                      lng: wp.snapshot_longitude,
                      label: wp.waypoint_type === 'VISIT' ? `OS: ${wp.operational_visits?.work_order || 'Visita'}` : (wp.waypoint_type === 'BASE_START' ? 'Início Base' : 'Fim Base'),
                      sequence_number: wp.sequence_number,
                      status: wp.waypoint_type === 'VISIT' ? (wp.operational_visits?.addresses?.geocoding_status || 'completed') : (routeDetails.route.technicians?.addresses?.geocoding_status || 'completed'),
                      type: wp.waypoint_type === 'VISIT' ? 'visit' : 'base',
                      original_address: wp.waypoint_type === 'VISIT' ? wp.operational_visits?.destination_address : 'Endereço Base',
                      technician: routeDetails.route.technicians.technician_name
                    }))} 
                    geometry={routeDetails.route.route_geometry} 
                  />
                </CardContent>
              </Card>

              {/* Lista de Pontos e Resumo */}
              <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
                <Card className="md:col-span-2">
                  <CardHeader className="py-3">
                    <CardTitle className="text-sm font-medium">Sequência da Rota</CardTitle>
                  </CardHeader>
                  <CardContent className="p-0">
                    <div className="max-h-[400px] overflow-y-auto">
                      <Table>
                        <TableHeader>
                          <TableRow className="text-[10px] uppercase">
                            <TableHead className="w-10">Seq</TableHead>
                            <TableHead>Ponto / Endereço</TableHead>
                            <TableHead>Status GEO</TableHead>
                            <TableHead className="text-right">Ação</TableHead>
                          </TableRow>
                        </TableHeader>
                        <TableBody>
                          {routeDetails.waypoints.map((wp: any) => (
                            <TableRow key={wp.id} className={wp.is_excluded ? 'opacity-50 bg-slate-50' : ''}>
                              <TableCell className="font-bold">{wp.sequence_number}</TableCell>
                              <TableCell>
                                <div className="text-xs font-medium">
                                  {wp.waypoint_type === 'VISIT' ? `OS: ${wp.operational_visits?.work_order || 'Sem WO'}` : (wp.waypoint_type === 'BASE_START' ? 'BASE INÍCIO' : 'BASE FIM')}
                                </div>
                                <div className="text-[9px] text-muted-foreground truncate max-w-[200px]" title={wp.operational_visits?.destination_address || 'Endereço Base'}>
                                  {wp.waypoint_type === 'VISIT' ? wp.operational_visits?.normalized_address || wp.operational_visits?.destination_address : 'Ponto de Apoio Operacional'}
                                </div>
                              </TableCell>
                              <TableCell>
                                {wp.waypoint_type === 'VISIT' 
                                  ? getGeoStatusIcon(wp.operational_visits?.addresses?.geocoding_status || 'unknown')
                                  : getGeoStatusIcon('completed')}
                              </TableCell>
                              <TableCell className="text-right">
                                {routeDetails.route.status !== 'LOCKED' && wp.waypoint_type === 'VISIT' && !wp.is_excluded && (
                                  <Button variant="ghost" size="icon" className="h-7 w-7 text-red-500" onClick={async () => {
                                      if(confirm("Deseja excluir este ponto da rota?")) {
                                          await excludeWpFn({ data: { waypointId: wp.id, reason: "Exclusão manual supervisor" } });
                                          handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
                                      }
                                  }}>
                                    <Trash2 className="w-4 h-4" />
                                  </Button>
                                )}
                              </TableCell>
                            </TableRow>
                          ))}
                        </TableBody>
                      </Table>
                    </div>
                  </CardContent>
                </Card>

                <Card className="h-fit">
                  <CardHeader className="py-3">
                    <CardTitle className="text-sm font-medium">Resumo e Aprovação</CardTitle>
                  </CardHeader>
                  <CardContent className="space-y-4">
                    <div className="space-y-2">
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Status:</span>
                        <div className="flex justify-end">
                          {getStatusBadge(
                            routeDetails.route.status, 
                            routeDetails.route.has_geocoding_failures, 
                            routeDetails.route.has_geocoding_warnings
                          )}
                        </div>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">KM Total:</span>
                        <span className="font-bold">{routeDetails.route.total_km?.toFixed(2) || 0} km</span>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Visitas (Inc/Enc):</span>
                        <span className="font-bold">
                          {routeDetails.waypoints.filter((wp: any) => wp.waypoint_type === 'VISIT' && !wp.is_excluded).length}/
                          {routeDetails.route.total_visits_found || 0}
                        </span>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Ignoradas/Falhas:</span>
                        <span className="font-bold text-orange-600">
                          {(routeDetails.route.total_visits_found || 0) - routeDetails.waypoints.filter((wp: any) => wp.waypoint_type === 'VISIT' && !wp.is_excluded).length}
                        </span>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Waypoints:</span>
                        <span className="font-bold">{routeDetails.waypoints.length}</span>
                      </div>

                    </div>


                    <div className="pt-4 border-t space-y-2">
                      {routeDetails.route.status === 'LOCKED' ? (
                        <div className="bg-slate-50 p-3 rounded border text-center space-y-1">
                          <CheckCircle className="w-6 h-6 text-green-500 mx-auto" />
                          <p className="text-xs font-bold text-slate-700 uppercase">Rota Bloqueada</p>
                          <p className="text-[10px] text-muted-foreground">Aprovada em {format(new Date(routeDetails.route.approved_at), 'dd/MM HH:mm')}</p>
                        </div>
                      ) : (
                        <>
                          <Button className="w-full bg-green-600 hover:bg-green-700" onClick={handleApprove}>
                            Aprovar Rota
                          </Button>
                          <Button className="w-full" variant="outline" onClick={() => {}}>
                            Editar Rota
                          </Button>

                          <p className="text-[9px] text-muted-foreground text-center">
                            Ao aprovar, a rota será bloqueada para futuras alterações e o KM será registrado para pagamento.
                          </p>
                        </>
                      )}
                    </div>
                  </CardContent>
                </Card>
              </div>
            </>
          )}
        </div>
      </div>
    </div>
  );
}
