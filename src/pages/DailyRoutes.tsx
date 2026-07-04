import React, { useState, useEffect, useMemo } from 'react';
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import { Home, Upload, Users, FlaskConical, Info, TrendingUp } from "lucide-react";
import { AppShell } from "@/components/AppShell";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { 
  listDailyRoutes, 
  getRouteDetails, 
  approveRoute, 
  excludeWaypoint, 
  reorderWaypoints,
  updateWaypointGeo,
  addManualStop,
  reopenRoute,
  getTechnicianDayVisits
} from '@/lib/api/daily-routes.functions';

import { runPhase5Test } from '@/lib/api/phase5-test.functions';
import { calculateRouteKM } from '@/lib/api/routing.functions';
import { updateAddressGeocoding, reGeocodeWithCity, retryGeocodePendingForTechnician } from '@/lib/api/geocoding.functions';
import { ExternalGeoAssistButton } from '@/components/routing/ExternalGeoAssistButton';
import { Phase5RouteMap } from '@/components/routing/Phase5RouteMap';
import { useCurrentProfile } from '@/hooks/use-current-profile';
import { can, isReadOnly, READ_ONLY_MESSAGE, REOPEN_BLOCKED_MESSAGE } from '@/lib/permissions';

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
  const [baseFilter, setBaseFilter] = useState<'ALL' | 'OK' | 'NO_BASE' | 'NO_GEO'>('ALL');
  const [selectedRoute, setSelectedRoute] = useState<any>(null);
  const [routeDetails, setRouteDetails] = useState<any>(null);
  const [fallbackVisits, setFallbackVisits] = useState<any>(null); // { technician, visits } quando não há rota
  const [selectedTechId, setSelectedTechId] = useState<string | null>(null);
  const [loadingDetails, setLoadingDetails] = useState(false);
  const [recalculating, setRecalculating] = useState(false);
  
  // Edit State
  const [isEditing, setIsEditing] = useState(false);
  const [pendingReorder, setPendingReorder] = useState(false);
  const [savingReorder, setSavingReorder] = useState(false);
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
  const [addingStop, setAddingStop] = useState(false);
  // Posição alvo: sequence_number do waypoint após o qual a parada será inserida (0 = antes de tudo, usa BASE_START).
  const [stopInsertAfter, setStopInsertAfter] = useState<string>("__BEFORE_BASE_END__");

  // Coordenadas operacionais padrão para Retorno à Base
  const RETURN_BASE_ADDRESS = "ALAMEDA DAS PALMEIRAS, 14 - PARQUE GUAJARÁ";
  const RETURN_BASE_LAT = "-1.3179097047206745";
  const RETURN_BASE_LNG = "-48.45438911992399";
  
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
  const getDayVisitsFn = useServerFn(getTechnicianDayVisits);
  const retryGeoPendingFn = useServerFn(retryGeocodePendingForTechnician);
  const [retryingGeo, setRetryingGeo] = useState(false);

  // Permissões por perfil (Fase 2). Server-side também valida.
  const { data: profile } = useCurrentProfile();
  const readOnly = isReadOnly(profile);
  const canApprove = can(profile, "approve_route");
  const canReopen = can(profile, "reopen_route");
  const canFixGeo = can(profile, "fix_geo");
  const canCalculate = can(profile, "calculate_route");
  const canAddStop = can(profile, "add_manual_stop");
  const canExcludeWp = can(profile, "exclude_waypoint");
  const canEditSeq = can(profile, "edit_sequence");
  const canRetryGeo = can(profile, "retry_geocode");
  const canEditAny = canEditSeq || canFixGeo || canAddStop || canExcludeWp;

  function denyIfReadOnly(action?: string): boolean {
    if (readOnly) {
      toast.error(READ_ONLY_MESSAGE);
      return true;
    }
    return false;
  }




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

  // Limpa estado visual antigo sempre que a data muda e recarrega a lista.
  useEffect(() => {
    setSelectedRoute(null);
    setRouteDetails(null);
    setFallbackVisits(null);
    setPendingReorder(false);
    setIsEditing(false);
    fetchRoutes();
  }, [date]);

  // Deep-link: ?date=YYYY-MM-DD&tech=<id> ao montar.
  useEffect(() => {
    if (typeof window === 'undefined') return;
    const sp = new URLSearchParams(window.location.search);
    const qd = sp.get('date');
    const qt = sp.get('tech');
    if (qd && /^\d{4}-\d{2}-\d{2}$/.test(qd)) setDate(qd);
    if (qt) setSelectedTechId(qt);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Re-abre rota do técnico selecionado quando a lista de rotas muda (mudança de data, refresh).
  useEffect(() => {
    if (!selectedTechId || loading) return;
    const r = routes.find((x: any) => x.technician_id === selectedTechId);
    if (!r) {
      // Técnico não visível para a data/escopo atual.
      if (routeDetails || fallbackVisits) {
        setRouteDetails(null);
        setFallbackVisits(null);
        setSelectedRoute(null);
      }
      return;
    }
    const currentRouteId = routeDetails?.route?.id ?? null;
    const sameRoute = currentRouteId && r.route_id && currentRouteId === r.route_id;
    const sameFallback = !r.route_id && fallbackVisits?.technician?.id === selectedTechId;
    if (sameRoute || sameFallback) return;

    if (r.route_id) {
      handleOpenRoute(r.route_id, r.technician_id);
    } else if ((r.visits_geo_pending || 0) > 0 && r.base_status === 'OK') {
      // Mostra painel de pendência GEO sem disparar processamento automático.
      setRouteDetails(null);
      setSelectedRoute(null);
      loadFallbackVisits(r.technician_id);
    } else {
      // Sem rota e sem pendência: limpa para mostrar estado vazio.
      setRouteDetails(null);
      setFallbackVisits(null);
      setSelectedRoute(null);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [routes, selectedTechId, loading]);

  const loadFallbackVisits = async (technicianId: string) => {
    try {
      const data = await getDayVisitsFn({ data: { technicianId, date } });
      setFallbackVisits(data);
    } catch (err: any) {
      toast.error("Erro ao carregar visitas: " + err.message);
    }
  };

  const handleOpenRoute = async (routeId: string | null, technicianId: string) => {
    setSelectedTechId(technicianId);
    const tech = routes.find(r => r.technician_id === technicianId);

    // Base inválida → bloqueia tudo
    if (tech && tech.base_status !== 'OK') {
      toast.error(
        tech.base_status === 'NO_BASE'
          ? 'Este técnico não possui base cadastrada. Cadastre a base antes de abrir o painel.'
          : 'A base deste técnico está cadastrada, mas sem geolocalização válida. Atualize a base antes de continuar.'
      );
      setRouteDetails(null);
      setFallbackVisits(null);
      return;
    }

    // Se já existe rota, abre detalhes normalmente
    if (routeId) {
      setLoadingDetails(true);
      setSelectedRoute(routeId);
      setPendingReorder(false);
      setFallbackVisits(null);
      try {
        const details = await getDetailsFn({ data: { routeId } });
        setRouteDetails(details);
      } catch (err: any) {
        toast.error("Erro ao carregar detalhes: " + err.message);
      } finally {
        setLoadingDetails(false);
      }
      return;
    }

    // Sem rota: se houver visitas pendentes de GEO, exibir painel de visitas em vez de tentar processar
    if (tech && (tech.visits_geo_pending || 0) > 0) {
      setRouteDetails(null);
      setSelectedRoute(null);
      toast.info("Este técnico possui base cadastrada, mas há visitas do dia sem geolocalização válida. Corrija a GEO dos atendimentos antes de calcular a rota.");
      await loadFallbackVisits(technicianId);
      return;
    }

    // Sem rota e sem pendência GEO: processar pela primeira vez
    const loadingToast = toast.loading("Processando rota pela primeira vez...");
    try {
      const result = await runProcessFn({ data: { technicianId, date } }) as any;
      if (result && 'routeId' in result && result.routeId) {
        await handleOpenRoute(result.routeId, technicianId);
        fetchRoutes();
      }
    } catch (err: any) {
      toast.error("Erro ao processar: " + err.message);
      await loadFallbackVisits(technicianId);
    } finally {
      toast.dismiss(loadingToast);
    }
  };

  const handleUpdateGeo = async () => {
    if (denyIfReadOnly()) return;
    if (!canFixGeo) { toast.error("Seu perfil não pode corrigir GEO."); return; }
    if (!selectedWaypoint || !newLat || !newLng || !correctionReason) {
      toast.error("Preencha todos os campos");
      return;
    }


    const addressId = selectedWaypoint.operational_visits?.address_id || selectedWaypoint.address_id;
    
    // Validação de UUID no frontend para evitar "undefined"
    const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    
    if (!addressId || !uuidRegex.test(addressId)) {
      toast.error("Não foi possível corrigir GEO: este ponto não possui address_id vinculado.");
      return;
    }

    const loadingToast = toast.loading("Salvando correção GEO...");
    try {
      await updateWpGeoFn({ 
        data: { 
          addressId,
          latitude: parseFloat(newLat),
          longitude: parseFloat(newLng),
          reason: correctionReason,
          routeId: selectedRoute,
          waypointId: selectedWaypoint.id,
          visitId: selectedWaypoint.operational_visit_id
        } 
      });
      toast.success("GEO atualizada!");
      setGeoModalOpen(false);
      handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
    } catch (err: any) {
      toast.error("Erro: " + err.message);
    } finally {
      toast.dismiss(loadingToast);
    }
  };

  const handleAddStop = async (event?: React.FormEvent<HTMLFormElement>) => {
    event?.preventDefault();

    console.log("handleAddStop disparou");
    console.log("[handleAddStop] click", {
      readOnly, canAddStop,
      routeStatus: routeDetails?.route?.status,
      selectedRoute,
      stopType, stopAddress, stopLat, stopLng, stopInsertAfter,
    });
    toast.info("Iniciando inclusão da parada...");

    if (addingStop) {
      toast.info("Inclusão de parada já está em andamento.");
      return;
    }

    if (denyIfReadOnly()) return;
    if (!canAddStop) { toast.error("Seu perfil não pode adicionar paradas."); return; }
    if (!selectedRoute || !routeDetails?.route?.technician_id) {
      toast.error("Rota não carregada. Reabra o painel da rota e tente novamente.");
      return;
    }
    if (routeDetails?.route?.status === 'LOCKED') {
      toast.error("Rota bloqueada. Reabra a rota antes de adicionar paradas.");
      return;
    }

    if (!stopType) {
      toast.error("Selecione o tipo da parada.");
      return;
    }
    if (!stopAddress || !stopLat || !stopLng) {
      toast.error("Preencha endereço, latitude e longitude.");
      return;
    }
    const latNum = parseFloat(stopLat);
    const lngNum = parseFloat(stopLng);
    if (Number.isNaN(latNum) || Number.isNaN(lngNum)) {
      toast.error("Latitude/Longitude inválidas.");
      return;
    }

    // Calcular sequenceNumber alvo a partir do waypoint escolhido pelo supervisor
    const waypoints = routeDetails?.waypoints || [];
    const baseEnd = waypoints.find((w: any) => w.waypoint_type === 'BASE_END');
    let targetSeq: number;
    if (stopInsertAfter === "__BEFORE_BASE_END__") {
      targetSeq = baseEnd ? baseEnd.sequence_number : waypoints.length + 1;
    } else {
      const ref = waypoints.find((w: any) => w.id === stopInsertAfter);
      if (!ref) {
        toast.error("Posição de inserção inválida.");
        return;
      }
      targetSeq = (ref.sequence_number || 0) + 1;
    }

    const loadingToast = toast.loading("Adicionando parada...");
    setAddingStop(true);
    try {
      const payload = {
        routeId: selectedRoute,
        technicianId: routeDetails.route.technician_id,
        date,
        stopType,
        address: stopAddress,
        latitude: latNum,
        longitude: lngNum,
        notes: stopNotes,
        sequenceNumber: targetSeq,
      };
      console.log("[handleAddStop] chamando addManualStop", payload);
      await addStopFn({ data: payload });
      // Só considerar sucesso após conseguir recarregar a rota (sequência + mapa).
      try {
        const details = await getDetailsFn({ data: { routeId: selectedRoute } });
        setRouteDetails(details);
      } catch (refetchErr: any) {
        toast.dismiss(loadingToast);
        console.error("[handleAddStop] refetch pós-parada falhou:", refetchErr);
        toast.error(
          "Parada gravada, mas falha ao recarregar a rota: " +
            (refetchErr?.message || refetchErr) +
            ". Recarregue a página."
        );
        return;
      }
      toast.dismiss(loadingToast);
      toast.success("Parada adicionada. Recalcule o KM com a nova sequência.");
      setStopModalOpen(false);
      // reset state
      setStopType("APOIO_A_OUTRO_TECNICO");
      setStopAddress("");
      setStopLat("");
      setStopLng("");
      setStopNotes("");
      setStopInsertAfter("__BEFORE_BASE_END__");
    } catch (err: any) {
      toast.dismiss(loadingToast);
      const msg =
        (err && (err.message || err.error_description || err.hint)) ||
        (typeof err === "string" ? err : null) ||
        "Falha desconhecida ao adicionar parada. Veja o console para detalhes.";
      console.error("[handleAddStop] erro:", err);
      toast.error("Erro ao adicionar parada: " + msg);
    } finally {
      setAddingStop(false);
    }
  };


  const handleReopen = async () => {
    if (denyIfReadOnly()) return;
    if (!canReopen) { toast.error(REOPEN_BLOCKED_MESSAGE); return; }
    if (!reopenReason) {
      toast.error("Informe o motivo da reabertura");
      return;
    }

    try {
      await reopenFn({ data: { routeId: selectedRoute, reason: reopenReason } });
      toast.success("Rota reaberta!");
      setReopenModalOpen(false);
      fetchRoutes();
      handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
    } catch (err: any) {
      toast.error("Erro ao reabrir: " + err.message);
    }
  };

  const handleMove = (waypointId: string, direction: 'up' | 'down') => {
    if (!routeDetails?.waypoints) return;
    const currentWps = [...routeDetails.waypoints];
    const index = currentWps.findIndex((w: any) => w.id === waypointId);
    if (index === -1) return;

    const target = currentWps[index];
    // Bases não podem ser movidas
    if (target.waypoint_type === 'BASE_START' || target.waypoint_type === 'BASE_END') {
      toast.error("BASE INÍCIO e BASE FIM não podem ser reordenados.");
      return;
    }

    // Pular waypoints excluídos ao trocar de posição
    let swapIndex = direction === 'up' ? index - 1 : index + 1;
    while (swapIndex >= 0 && swapIndex < currentWps.length && currentWps[swapIndex]?.is_excluded) {
      swapIndex = direction === 'up' ? swapIndex - 1 : swapIndex + 1;
    }
    if (swapIndex < 0 || swapIndex >= currentWps.length) return;
    const swapTarget = currentWps[swapIndex];
    // Não permitir cruzar com uma base
    if (swapTarget.waypoint_type === 'BASE_START' || swapTarget.waypoint_type === 'BASE_END') {
      toast.error("Não é possível mover um ponto para antes da BASE INÍCIO ou depois da BASE FIM.");
      return;
    }

    [currentWps[index], currentWps[swapIndex]] = [currentWps[swapIndex], currentWps[index]];
    // Renumerar sequence_number na ordem visual
    const reseq = currentWps.map((w: any, i: number) => ({ ...w, sequence_number: i + 1 }));
    setRouteDetails({ ...routeDetails, waypoints: reseq });
    setPendingReorder(true);
  };

  const handleSaveReorder = async () => {
    if (denyIfReadOnly()) return;
    if (!canEditSeq) { toast.error("Seu perfil não pode editar a sequência."); return; }
    if (!selectedRoute || !routeDetails?.waypoints) return;

    setSavingReorder(true);
    const loadingToast = toast.loading("Salvando nova sequência...");
    try {
      const updated = routeDetails.waypoints.map((w: any, i: number) => ({
        id: w.id,
        sequence_number: i + 1,
      }));
      await reorderWpFn({ data: { routeId: selectedRoute, waypoints: updated } });
      toast.success("Sequência salva. Recalcule o KM com a nova ordem antes de aprovar.");
      setPendingReorder(false);
      setIsEditing(false);
      await handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
    } catch (err: any) {
      toast.error("Erro ao salvar reordenação: " + err.message);
    } finally {
      setSavingReorder(false);
      toast.dismiss(loadingToast);
    }
  };

  const handleCancelEdit = async () => {
    if (pendingReorder) {
      if (!confirm("Você tem alterações de ordem não salvas. Descartar?")) return;
      // Recarregar do servidor para descartar mudanças locais
      await handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
    }
    setPendingReorder(false);
    setIsEditing(false);
  };


  const handleRecalculate = async () => {
    if (denyIfReadOnly()) return;
    if (!canCalculate) { toast.error("Seu perfil não pode calcular/recalcular rotas."); return; }
    if (!selectedRoute) return;

    setRecalculating(true);
    const loadingToast = toast.loading("Recalculando KM via OSRM...");
    
    // Logs temporários para debug
    console.log("[handleRecalculate] Iniciando recálculo:", {
      routeId: selectedRoute,
      currentStatus: routeDetails?.route?.status
    });

    try {
      const result = await calculateKmFn({ data: { routeId: selectedRoute } }) as any;
      console.log("[handleRecalculate] Resposta completa da função:", result);
      
      if (result.success) {
        toast.success(`Rota recalculada: ${(result.totalDistanceMeters / 1000).toFixed(2)} KM`);
        await handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
        await fetchRoutes();
      } else {
        console.error("[handleRecalculate] Erro retornado:", result);
        const msg = result.message || "Erro desconhecido no recálculo.";
        toast.error(msg, { duration: 8000 });
      }

    } catch (err: any) {
      console.error("[handleRecalculate] Exceção:", err);
      toast.error("Erro no recálculo: " + err.message);
    } finally {
      setRecalculating(false);
      toast.dismiss(loadingToast);
    }
  };

  const handleApprove = async () => {
    if (denyIfReadOnly()) return;
    if (!canApprove) { toast.error("Seu perfil não pode aprovar rotas."); return; }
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
      case 'PENDING_GEO': return <Badge variant="outline" className="text-amber-500 border-amber-500">Pendente GEO</Badge>;
      case 'NO_VISITS': return <Badge variant="outline" className="text-slate-400 border-slate-300">Sem Visitas</Badge>;
      default: return <Badge variant="secondary">{status}</Badge>;
    }
  };

  const getBaseBadge = (baseStatus?: string) => {
    if (baseStatus === 'OK') return <Badge variant="outline" className="text-green-700 border-green-300 bg-green-50"><CheckCircle2 className="w-3 h-3 mr-1" />Base OK</Badge>;
    if (baseStatus === 'NO_GEO') return <Badge variant="outline" className="text-orange-700 border-orange-300 bg-orange-50"><AlertCircle className="w-3 h-3 mr-1" />Base sem GEO</Badge>;
    return <Badge variant="outline" className="text-red-700 border-red-300 bg-red-50"><XCircle className="w-3 h-3 mr-1" />Sem base</Badge>;
  };

  const getVisitsBadge = (count?: number, pending?: number) => {
    const c = count || 0;
    const p = pending || 0;
    if (c === 0) return null;
    if (p === 0) return <Badge variant="outline" className="text-green-700 border-green-300 bg-green-50">Visitas GEO OK ({c})</Badge>;
    return <Badge variant="outline" className="text-amber-700 border-amber-300 bg-amber-50"><AlertCircle className="w-3 h-3 mr-1" />Visitas GEO pendente ({p}/{c})</Badge>;
  };

  const visibleRoutes = useMemo(() => {
    if (baseFilter === 'ALL') return routes;
    return routes.filter(r => r.base_status === baseFilter);
  }, [routes, baseFilter]);




  const getGeoStatusLabel = (status: string, source?: string) => {
    if (source === 'manual' || status === 'manual') return { label: 'Manual', color: 'text-blue-600 bg-blue-50 border-blue-100' };
    if (status === 'completed') return { label: 'Automático', color: 'text-green-600 bg-green-50 border-green-100' };
    if (status === 'pending') return { label: 'Pendente', color: 'text-amber-600 bg-amber-50 border-amber-100' };
    if (status === 'failed' || status === 'unknown') return { label: 'Falha', color: 'text-red-600 bg-red-50 border-red-100' };
    if (status === 'GEO_SUSPEITA') return { label: 'Suspeito', color: 'text-orange-600 bg-orange-50 border-orange-100' };
    return { label: status, color: 'text-slate-600 bg-slate-50 border-slate-100' };
  };

  const getGeoStatusIcon = (status: string, source?: string) => {
    if (source === 'manual' || status === 'manual') return <CheckCircle2 className="w-3.5 h-3.5 text-blue-500" />;
    if (status === 'completed') return <CheckCircle2 className="w-3.5 h-3.5 text-green-500" />;
    if (status === 'GEO_SUSPEITA') return <AlertCircle className="w-3.5 h-3.5 text-amber-500" />;
    return <XCircle className="w-3.5 h-3.5 text-red-500" />;
  };

  // Resumo do dia (deriva de `routes`)
  const summary = useMemo(() => {
    const withVisits = routes.filter(r => (r.visits_count || 0) > 0);
    const calculated = routes.filter(r => ['CALCULATED', 'LOCKED'].includes(r.status));
    const locked = routes.filter(r => r.status === 'LOCKED');
    const techsPendingGeo = routes.filter(r => (r.visits_geo_pending || 0) > 0);
    const totalKm = routes.reduce((acc, r) => acc + (Number(r.total_km) || 0), 0);
    const totalVisits = routes.reduce((acc, r) => acc + (Number(r.visits_count) || 0), 0);
    const visitsPending = routes.reduce((acc, r) => acc + (Number(r.visits_geo_pending) || 0), 0);
    const avgKm = calculated.length > 0 ? totalKm / calculated.length : 0;
    return {
      techsWithVisits: withVisits.length,
      calculated: calculated.length,
      locked: locked.length,
      techsPendingGeo: techsPendingGeo.length,
      totalKm,
      avgKm,
      totalVisits,
      visitsPending,
    };
  }, [routes]);

  const getRowStatusColor = (r: any) => {
    if (r.status === 'LOCKED') return 'border-l-green-500 bg-green-50/40';
    if (r.has_geocoding_failures) return 'border-l-red-500 bg-red-50/40';
    if (r.status === 'PENDING') return 'border-l-amber-500 bg-amber-50/40';
    if (['CALCULATED', 'READY_FOR_CALCULATION'].includes(r.status)) return 'border-l-blue-500 bg-blue-50/40';
    return 'border-l-slate-200';
  };

  const selectedTech = useMemo(
    () => routes.find((r) => r.technician_id === selectedTechId) || null,
    [routes, selectedTechId]
  );

  return (
    <AppShell
      insetClassName="bg-[radial-gradient(ellipse_at_top,_var(--accent)_0%,_var(--background)_45%)] font-sans"
      headerActions={
        <>
          <Input
            type="date"
            className="h-9 w-auto rounded-lg border-border bg-card shadow-sm"
            value={date}
            onChange={(e) => setDate(e.target.value)}
          />
          <Button
            variant="outline"
            size="icon"
            className="h-9 w-9 rounded-lg shadow-sm"
            onClick={fetchRoutes}
            disabled={loading}
          >
            <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
          </Button>
        </>
      }
    >

        <div className="mx-auto w-full max-w-[1500px] py-8 px-6 space-y-6">
          <header className="flex flex-col gap-1">
            <p className="text-[11px] font-semibold uppercase tracking-[0.12em] text-primary/70">
              Operação
            </p>
            <h1 className="text-[28px] font-semibold leading-9 tracking-tight text-foreground">
              Rotas do Dia
            </h1>
            <p className="text-[14px] leading-5 text-muted-foreground max-w-xl">
              Gestão operacional de deslocamentos e auditoria de KM por técnico.
            </p>
          </header>

          {/* Bloco informativo */}
          <div className="flex items-start gap-3 rounded-xl border border-primary/10 bg-card/80 px-4 py-3 text-sm text-foreground/80 shadow-sm">
            <div className="mt-0.5 flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-primary/10 text-primary">
              <Info className="w-3.5 h-3.5" />
            </div>
            <span>
              Use esta tela para validar a rota diária do técnico, corrigir geolocalização se necessário,
              recalcular o KM e aprovar a rota.
            </span>
          </div>

          {/* Resumo do Dia */}
          <Card className="rounded-2xl border-border/60 shadow-sm">
            <CardHeader className="pb-3">
              <CardTitle className="text-[15px] font-semibold flex items-center gap-2 text-foreground">
                <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary">
                  <TrendingUp className="w-3.5 h-3.5" />
                </span>
                Resumo do Dia — {format(new Date(date + 'T00:00:00'), "dd 'de' MMMM 'de' yyyy", { locale: ptBR })}
              </CardTitle>
            </CardHeader>
            <CardContent>
              <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
                {[
                  { label: 'Técnicos com visita', value: summary.techsWithVisits, accent: 'bg-slate-400' },
                  { label: 'Total de visitas', value: summary.totalVisits, accent: 'bg-slate-400' },
                  { label: 'Visitas com pendência GEO', value: summary.visitsPending, color: 'text-red-600', accent: 'bg-red-500' },
                  { label: 'Técnicos com pendência GEO', value: summary.techsPendingGeo, color: 'text-amber-600', accent: 'bg-amber-500' },
                  { label: 'Rotas calculadas', value: summary.calculated, color: 'text-blue-600', accent: 'bg-blue-500' },
                  { label: 'Rotas aprovadas/bloqueadas', value: summary.locked, color: 'text-green-600', accent: 'bg-green-500' },
                  { label: 'KM total no dia', value: `${summary.totalKm.toFixed(2)} km`, accent: 'bg-primary' },
                  { label: 'Média KM/técnico', value: `${summary.avgKm.toFixed(2)} km`, accent: 'bg-primary' },
                ].map((c: any) => (
                  <div key={c.label} className="group relative overflow-hidden rounded-xl border border-border/60 bg-card px-4 py-3 shadow-[0_1px_2px_rgba(0,24,54,0.04)] transition hover:shadow-md hover:border-border">
                    <div className={`absolute left-0 top-0 h-full w-[3px] ${c.accent}`} />
                    <div className="text-[10px] font-semibold uppercase tracking-wider text-muted-foreground">{c.label}</div>
                    <div className={`mt-1 text-2xl font-semibold tracking-tight ${c.color || 'text-foreground'}`}>{c.value}</div>
                  </div>
                ))}
              </div>
            </CardContent>
          </Card>

          {/* Seletor de Técnico */}
          <Card className="rounded-2xl border-border/60 shadow-sm">
            <CardHeader className="pb-3">
              <CardTitle className="text-[15px] font-semibold flex items-center gap-2">
                <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary">
                  <Filter className="w-3.5 h-3.5" />
                </span>
                Técnico
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <div className="flex flex-wrap gap-1.5">
                {([
                  { id: 'ALL', label: 'Todos' },
                  { id: 'OK', label: 'Com base válida' },
                  { id: 'NO_BASE', label: 'Sem base' },
                  { id: 'NO_GEO', label: 'Base sem GEO' },
                ] as const).map((f) => (
                  <button
                    key={f.id}
                    onClick={() => setBaseFilter(f.id)}
                    className={
                      baseFilter === f.id
                        ? 'rounded-full bg-primary px-3 py-1 text-[11px] font-medium text-primary-foreground shadow-sm'
                        : 'rounded-full border border-border bg-card px-3 py-1 text-[11px] font-medium text-muted-foreground hover:bg-muted hover:text-foreground transition'
                    }
                  >
                    {f.label}
                  </button>
                ))}
                <span className="ml-auto text-[11px] text-muted-foreground self-center">
                  {visibleRoutes.length} técnico(s)
                </span>
              </div>

              <Select
                value={selectedTechId ?? undefined}
                onValueChange={(val) => {
                  const r = routes.find((x) => x.technician_id === val);
                  if (!r) return;
                  handleOpenRoute(r.route_id, r.technician_id);
                }}
              >
                <SelectTrigger className="h-11 rounded-lg">
                  <SelectValue placeholder="Selecione um técnico para ver mapa, sequência e ações" />
                </SelectTrigger>
                <SelectContent className="max-h-[420px]">
                  {visibleRoutes.length === 0 && (
                    <div className="px-3 py-6 text-center text-xs text-muted-foreground">
                      Nenhum técnico para este filtro.
                    </div>
                  )}
                  {visibleRoutes.map((r) => {
                    const baseInvalid = r.base_status !== 'OK';
                    return (
                      <SelectItem
                        key={r.technician_id}
                        value={r.technician_id}
                        disabled={baseInvalid}
                      >
                        <div className="flex flex-col gap-0.5">
                          <span className="font-medium text-sm">{r.technician_name}</span>
                          <span className="text-[10px] text-muted-foreground">
                            {r.base_status === 'OK'
                              ? 'Base OK'
                              : r.base_status === 'NO_GEO'
                              ? 'Base sem GEO'
                              : 'Sem base'}
                            {(r.visits_count || 0) > 0 && (
                              <>
                                {' · '}
                                {(r.visits_geo_pending || 0) > 0
                                  ? `GEO pendente ${r.visits_geo_pending}/${r.visits_count}`
                                  : `GEO OK (${r.visits_count})`}
                              </>
                            )}
                          </span>
                        </div>
                      </SelectItem>
                    );
                  })}
                </SelectContent>
              </Select>

              {selectedTech && (
                <div className="rounded-xl border border-border/60 bg-muted/30 p-3 space-y-2">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="text-sm font-medium text-foreground">{selectedTech.technician_name}</span>
                    {getBaseBadge(selectedTech.base_status)}
                    {getVisitsBadge(selectedTech.visits_count, selectedTech.visits_geo_pending)}
                    {getStatusBadge(selectedTech.status, selectedTech.has_geocoding_failures, selectedTech.has_geocoding_warnings)}
                  </div>
                  <div className="text-[11px] text-muted-foreground flex items-center gap-1">
                    <MapPin className="w-3 h-3" /> {selectedTech.base_full_address || 'Base não cadastrada'}
                  </div>
                  {selectedTech.base_status !== 'OK' && (
                    <div className="text-[11px] text-red-700">
                      {selectedTech.base_status === 'NO_BASE' ? 'Sem base cadastrada.' : 'Base sem GEO.'}{' '}
                      <Link to="/technicians-base" className="underline text-blue-700 hover:text-blue-900">
                        Cadastrar base
                      </Link>
                    </div>
                  )}
                  {selectedTech.base_status === 'OK' && (selectedTech.visits_geo_pending || 0) > 0 && (
                    <div className="text-[11px] text-amber-700">
                      Há visitas sem GEO. Corrija antes de calcular a rota.
                    </div>
                  )}
                </div>
              )}
            </CardContent>
          </Card>

          {/* Detalhe da Rota */}
          <div className="space-y-6">

          {!routeDetails && !fallbackVisits ? (
            <Card className="h-[400px] flex items-center justify-center rounded-2xl border-2 border-dashed border-border/60 bg-card/40 shadow-sm">
              <div className="text-center space-y-3">
                <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-2xl bg-primary/5">
                  <Navigation className="w-7 h-7 text-primary/40" />
                </div>
                <p className="text-sm text-muted-foreground max-w-xs">Selecione um técnico na lista ao lado para visualizar os detalhes da rota.</p>
              </div>
            </Card>

          ) : !routeDetails && fallbackVisits ? (
            (() => {
              const tech = fallbackVisits.technician;
              const baseAddr: any = Array.isArray(tech?.addresses) ? tech.addresses[0] : tech?.addresses;
              const visitsWithGeo = (fallbackVisits.visits || []).map((v: any) => {
                const addr: any = Array.isArray(v.addresses) ? v.addresses[0] : v.addresses;
                const lat = v.snapshot_latitude ?? addr?.latitude ?? null;
                const lng = v.snapshot_longitude ?? addr?.longitude ?? null;
                const hasGeo = lat != null && lng != null;
                return { v, addr, lat, lng, hasGeo };
              });
              const pendingCount = visitsWithGeo.filter((x: any) => !x.hasGeo).length;
              const mapPoints: any[] = [];
              if (baseAddr?.latitude != null && baseAddr?.longitude != null) {
                mapPoints.push({
                  lat: Number(baseAddr.latitude),
                  lng: Number(baseAddr.longitude),
                  label: 'Base',
                  sequence_number: 0,
                  status: baseAddr.geocoding_status || 'completed',
                  type: 'base',
                  original_address: baseAddr.full_address || 'Base',
                  technician: tech?.technician_name,
                });
              }
              visitsWithGeo.filter((x: any) => x.hasGeo).forEach((x: any, i: number) => {
                mapPoints.push({
                  lat: Number(x.lat),
                  lng: Number(x.lng),
                  label: `OS ${x.v.work_order || 'Visita'}`,
                  sequence_number: i + 1,
                  status: x.addr?.geocoding_status || 'completed',
                  type: 'visit',
                  original_address: x.v.destination_address || x.v.normalized_address || x.addr?.full_address,
                  technician: tech?.technician_name,
                });
              });
              const isReadyForCalculation = pendingCount === 0 && visitsWithGeo.length > 0;
              return (
                <>
                  {/* Bloco de status: pronto para cálculo OU pendência GEO */}
                  {isReadyForCalculation ? (
                    <div className="rounded-lg border border-emerald-300 bg-emerald-50 px-4 py-3 text-sm text-emerald-900 flex items-start gap-3">
                      <CheckCircle2 className="w-5 h-5 mt-0.5 shrink-0" />
                      <div className="flex-1 space-y-2">
                        <div>
                          <strong>Pronta para cálculo.</strong>
                          <p className="mt-1">
                            Todas as visitas com GEO OK. Clique em <em>Calcular rota</em> para gerar o trajeto via OSRM,
                            KM total, sequência e resumo para aprovação.
                          </p>
                        </div>
                        <Button
                          size="sm"
                          className="bg-emerald-600 hover:bg-emerald-700 text-white"
                          disabled={recalculating || !canCalculate}
                          title={!canCalculate ? READ_ONLY_MESSAGE : undefined}
                          onClick={async () => {
                            if (!selectedTechId) return;
                            if (denyIfReadOnly()) return;
                            if (!canCalculate) { toast.error("Seu perfil não pode calcular rotas."); return; }
                            setRecalculating(true);

                            const t = toast.loading("Calculando rota...");
                            try {
                              const result = await runProcessFn({ data: { technicianId: selectedTechId, date } }) as any;
                              toast.dismiss(t);
                              if (result && 'routeId' in result && result.routeId) {
                                toast.success("Rota calculada.");
                                await fetchRoutes();
                                await handleOpenRoute(result.routeId, selectedTechId);
                              } else {
                                toast.error(result?.message || "Falha ao calcular rota.");
                              }
                            } catch (err: any) {
                              toast.dismiss(t);
                              toast.error("Erro: " + err.message);
                            } finally {
                              setRecalculating(false);
                            }
                          }}
                        >
                          {recalculating ? (
                            <><Loader2 className="w-3.5 h-3.5 mr-1 animate-spin" /> Calculando...</>
                          ) : (
                            <><Navigation className="w-3.5 h-3.5 mr-1" /> Calcular rota</>
                          )}
                        </Button>
                      </div>
                    </div>
                  ) : (
                    <div className="rounded-lg border border-amber-300 bg-amber-50 px-4 py-3 text-sm text-amber-900 flex items-start gap-3">
                      <AlertCircle className="w-5 h-5 mt-0.5 shrink-0" />
                      <div className="flex-1 space-y-2">
                        <div>
                          <strong>Rota ainda não calculada.</strong>
                          <p className="mt-1">
                            Corrija as visitas sem GEO para liberar o cálculo da rota. Após o cálculo,
                            as opções <em>Editar Rota</em>, <em>Adicionar Parada</em>, <em>Recalcular</em> e
                            <em> Aprovar</em> ficarão disponíveis.
                          </p>
                        </div>
                        <Button
                          size="sm"
                          variant="outline"
                          disabled
                          title="Indisponível enquanto houver visitas sem GEO."
                          className="bg-white cursor-not-allowed"
                        >
                          <Navigation className="w-3.5 h-3.5 mr-1" /> Calcular rota
                        </Button>
                        <p className="text-[11px] text-amber-700">
                          Indisponível enquanto houver visitas sem GEO.
                        </p>
                      </div>
                    </div>
                  )}

                  <Card>
                    <CardHeader className="py-3 flex flex-row items-center justify-between">
                      <CardTitle className="text-sm font-medium flex items-center gap-2">
                        <Navigation className="w-4 h-4" /> Mapa — {tech?.technician_name}
                      </CardTitle>
                      {isReadyForCalculation ? (
                        <Badge variant="outline" className="text-emerald-700 border-emerald-300 bg-emerald-50 text-xs">
                          <CheckCircle2 className="w-3 h-3 mr-1" /> Pronta para cálculo
                        </Badge>
                      ) : (
                        <Badge variant="outline" className="text-amber-700 border-amber-300 bg-amber-50 text-xs">
                          <AlertCircle className="w-3 h-3 mr-1" /> Rota não calculada
                        </Badge>
                      )}
                    </CardHeader>
                    <CardContent className="p-0 relative">
                      <Phase5RouteMap points={mapPoints} />
                      {mapPoints.filter(p => p.type === 'visit').length === 0 && (
                        <div className="absolute inset-x-0 bottom-3 mx-3 rounded-md bg-white/95 border border-amber-200 px-3 py-2 text-xs text-amber-900 text-center shadow">
                          Nenhuma visita com GEO válida para exibir ainda.
                        </div>
                      )}
                      {isReadyForCalculation && (
                        <div className="absolute inset-x-0 bottom-3 mx-3 rounded-md bg-white/95 border border-slate-200 px-3 py-2 text-[11px] text-slate-600 text-center shadow">
                          Pré-visualização dos pontos. O trajeto (linha) só será desenhado após o cálculo via OSRM.
                        </div>
                      )}
                    </CardContent>
                  </Card>

                  {/* Bloco de visitas pendentes — apenas quando há pendência GEO */}
                  {!isReadyForCalculation && (
                    <Card>
                      <CardHeader className="py-3">
                        <CardTitle className="text-base flex items-center gap-2">
                          <AlertCircle className="w-4 h-4 text-amber-600" />
                          Visitas pendentes de GEO ({pendingCount})
                        </CardTitle>
                      </CardHeader>
                      <CardContent className="space-y-3">
                        <div className="rounded-md border border-amber-200 bg-amber-50 px-3 py-2 text-sm text-amber-900 flex items-start justify-between gap-3">
                          <span className="flex-1">Há visitas sem geolocalização. Tente a geocodificação automática extra antes de corrigir manualmente.</span>
                          <Button
                            size="sm"
                            variant="outline"
                            className="h-8 text-xs shrink-0 border-amber-300 bg-white hover:bg-amber-100"
                            disabled={retryingGeo || pendingCount === 0 || !canRetryGeo}
                            title={!canRetryGeo ? READ_ONLY_MESSAGE : undefined}
                            onClick={async () => {
                              if (!selectedTechId) return;
                              if (denyIfReadOnly()) return;
                              if (!canRetryGeo) { toast.error("Sem permissão para geocodificar."); return; }

                              setRetryingGeo(true);
                              const t = toast.loading("Tentando geocodificar pendentes...");
                              try {
                                const r: any = await retryGeoPendingFn({ data: { technicianId: selectedTechId, date } } as any);
                                toast.dismiss(t);
                                toast.success(`Tentados: ${r.attempted} · OK: ${r.success} · Sem GEO: ${r.failed}`);
                                await loadFallbackVisits(selectedTechId);
                                await fetchRoutes();
                              } catch (err: any) {
                                toast.dismiss(t);
                                toast.error("Erro: " + (err?.message || err));
                              } finally {
                                setRetryingGeo(false);
                              }
                            }}
                          >
                            {retryingGeo ? <Loader2 className="w-3 h-3 mr-1 animate-spin" /> : <RefreshCw className="w-3 h-3 mr-1" />}
                            Tentar geocodificar pendentes
                          </Button>
                        </div>
                        {visitsWithGeo.length === 0 ? (
                          <p className="text-sm text-muted-foreground">Nenhuma visita encontrada para este técnico nesta data.</p>
                        ) : (
                          <div className="divide-y border rounded-md">
                            {visitsWithGeo.map(({ v, addr, hasGeo }: any) => (
                              <div key={v.id} className="p-3 text-sm flex items-start justify-between gap-3">
                                <div className="min-w-0">
                                  <div className="font-medium truncate">
                                    {v.contract_number ? `Contrato ${v.contract_number}` : 'Visita'} · OS {v.work_order || 'S/N'}
                                  </div>
                                  <div className="text-xs text-muted-foreground truncate">
                                    {v.destination_address || v.normalized_address || addr?.full_address || '---'}
                                  </div>
                                  {v.start_time && (
                                    <div className="text-[11px] text-muted-foreground flex items-center gap-1 mt-1">
                                      <Clock className="w-3 h-3" /> {v.start_time?.substring(0,5)}{v.end_time ? ` - ${v.end_time.substring(0,5)}` : ''}
                                    </div>
                                  )}
                                </div>
                                <div className="shrink-0 flex items-center gap-2">
                                  {hasGeo ? (
                                    <Badge variant="outline" className="text-green-700 border-green-300 bg-green-50"><CheckCircle2 className="w-3 h-3 mr-1" />GEO OK</Badge>
                                  ) : (
                                    <Badge variant="outline" className="text-red-700 border-red-300 bg-red-50"><XCircle className="w-3 h-3 mr-1" />Sem GEO</Badge>
                                  )}
                                  {!hasGeo && addr?.id && (
                                    <>
                                      <Button
                                        size="sm"
                                        variant="outline"
                                        className="h-7 text-xs"
                                        onClick={async () => {
                                          const lat = prompt("Nova latitude:");
                                          const lng = prompt("Nova longitude:");
                                          const reason = prompt("Motivo da correção:") || "Correção manual";
                                          if (!lat || !lng) return;
                                          try {
                                            await updateGeoFn({ data: { addressId: addr.id, latitude: parseFloat(lat), longitude: parseFloat(lng), reason, status: 'manual', isManual: true } } as any);
                                            toast.success("GEO corrigida.");
                                            await loadFallbackVisits(selectedTechId!);
                                            await fetchRoutes();
                                          } catch (err: any) {
                                            toast.error("Erro: " + err.message);
                                          }
                                        }}
                                      >
                                        <Edit2 className="w-3 h-3 mr-1" /> Corrigir GEO
                                      </Button>
                                      <ExternalGeoAssistButton
                                        addressId={addr.id}
                                        fullAddress={v.destination_address || v.normalized_address || addr?.full_address || ''}
                                        onSaved={async () => {
                                          await loadFallbackVisits(selectedTechId!);
                                          await fetchRoutes();
                                        }}
                                      />
                                    </>
                                  )}
                                </div>
                              </div>
                            ))}
                          </div>
                        )}
                      </CardContent>
                    </Card>
                  )}
                </>
              );
            })()

          ) : (
            <>
              {/* Alerta complementar de pendências GEO (não substitui o painel da rota) */}
              {(() => {
                const tech = routes.find(r => r.technician_id === routeDetails.route.technician_id);
                const pending = tech?.visits_geo_pending || 0;
                if (!pending) return null;
                return (
                  <div className="flex items-start gap-3 rounded-lg border border-amber-200 bg-amber-50/70 px-4 py-3 text-sm text-amber-900">
                    <AlertCircle className="w-4 h-4 mt-0.5 shrink-0" />
                    <div className="flex-1">
                      <strong>Atenção:</strong> este técnico possui {pending} visita(s) sem geolocalização válida.
                      A rota abaixo já está calculada, mas para garantir cobertura completa corrija a GEO das visitas pendentes e recalcule.
                    </div>
                  </div>
                );
              })()}

              {/* Mapa + Sequência lado a lado */}
              <div className="grid grid-cols-1 lg:grid-cols-12 gap-6">
              <Card className="lg:col-span-8 overflow-hidden rounded-2xl border-border/60 shadow-sm">

                <CardHeader className="py-3 px-4 flex flex-row items-center justify-between border-b border-border/60 bg-muted/30">
                  <CardTitle className="text-[14px] font-semibold flex items-center gap-2">
                    <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary">
                      <Navigation className="w-3.5 h-3.5" />
                    </span>
                    Mapa da Rota — {routeDetails.route.technicians.technician_name}
                  </CardTitle>
                  <div className="flex items-center gap-2">
                     <Badge className="rounded-full bg-primary text-primary-foreground text-[11px] px-2.5 py-0.5 shadow-sm">
                       {routeDetails.route.total_km?.toFixed(2) || 0} KM
                     </Badge>
                     {routeDetails.route.status !== 'LOCKED' && canCalculate && (
                       <Button 
                         size="sm" 
                         variant="outline" 
                         className="h-8 rounded-full text-xs" 
                         onClick={handleRecalculate}
                         disabled={recalculating}
                       >
                         {recalculating ? (
                           <><Loader2 className="w-3 h-3 mr-1 animate-spin" /> Recalculando...</>
                         ) : (
                           <><RefreshCw className="w-3 h-3 mr-1" /> Recalcular</>
                         )}
                       </Button>
                     )}
                  </div>
                </CardHeader>
                <CardContent className="p-0">
                  <Phase5RouteMap 
                    points={routeDetails.waypoints
                      .filter((wp: any) => !wp.is_excluded)
                      .map((wp: any, idx: number) => {
                        const isVisit = wp.waypoint_type === 'VISIT';
                        const isManual = wp.waypoint_type === 'MANUAL_STOP';
                        const isBaseStart = wp.waypoint_type === 'BASE_START';
                        let label = isBaseStart ? 'Início Base' : 'Fim Base';
                        if (isVisit) label = `OS: ${wp.operational_visits?.work_order || 'Visita'}`;
                        if (isManual) label = `Parada: ${wp.operational_visits?.stop_reason || 'Manual'}`;
                        return {
                          lat: wp.snapshot_latitude,
                          lng: wp.snapshot_longitude,
                          label,
                          sequence_number: idx + 1,
                          status: (isVisit || isManual) ? (wp.operational_visits?.addresses?.geocoding_status || 'manual') : (routeDetails.route.technicians?.addresses?.geocoding_status || 'completed'),
                          type: (isVisit || isManual) ? 'visit' : 'base',
                          original_address: (isVisit || isManual) ? wp.operational_visits?.destination_address : 'Endereço Base',
                          technician: routeDetails.route.technicians.technician_name
                        };
                      })}
                    geometry={routeDetails.route.route_geometry} 
                  />

                </CardContent>
              </Card>

              {/* Sequência da Rota — lateral ao mapa */}
              <Card className="lg:col-span-4 rounded-2xl border-border/60 shadow-sm">

                  <CardHeader className="py-3 border-b border-border/60">
                    <CardTitle className="text-[14px] font-semibold">Sequência da Rota</CardTitle>

                  </CardHeader>
                  <CardContent className="p-0">
                    {(() => {
                      const activeWps = routeDetails.waypoints.filter((w: any) => !w.is_excluded);
                      const excludedWps = routeDetails.waypoints.filter((w: any) => w.is_excluded);
                      return (
                        <>
                          <div className="max-h-[500px] overflow-y-auto">
                            <div className="divide-y">
                              {activeWps.map((wp: any, displayIdx: number) => {
                                const isVisit = wp.waypoint_type === 'VISIT';
                                const isManual = wp.waypoint_type === 'MANUAL_STOP';
                                const visit = wp.operational_visits;
                                const displayNum = displayIdx + 1;

                                const addressParts = [
                                  visit?.street_name || visit?.destination_address,
                                  visit?.house_number,
                                  visit?.neighborhood,
                                  visit?.city,
                                  visit?.state,
                                  visit?.postal_code
                                ].filter(Boolean);

                                const fullAddress = (isVisit || isManual)
                                  ? (addressParts.length > 1 ? addressParts.join(', ') : (visit?.normalized_address || visit?.destination_address))
                                  : (routeDetails.route.technicians?.addresses?.full_address || 'Endereço da Base');

                                const startTime = visit?.start_time ? visit.start_time.substring(0, 5) : null;
                                const endTime = visit?.end_time ? visit.end_time.substring(0, 5) : null;
                                const timeRange = startTime && endTime ? `${startTime} - ${endTime}` : (startTime || '---');

                                return (
                                  <div key={wp.id} className={`p-3 space-y-1 ${isManual ? 'bg-blue-50/40' : ''}`}>
                                    <div className="flex items-center justify-between">
                                      <div className="flex items-center gap-3">
                                        <span className="font-bold text-sm min-w-[20px]">{displayNum}</span>
                                        <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
                                          <span className="text-xs font-semibold uppercase">
                                            {isVisit
                                              ? `Contrato: ${visit?.contract_number || 'S/N'}`
                                              : isManual
                                                ? `PARADA: ${(visit?.stop_reason || 'MANUAL').replace(/_/g, ' ')}`
                                                : (wp.waypoint_type === 'BASE_START' ? 'BASE INÍCIO' : 'BASE FIM')}
                                          </span>
                                          {isManual && (
                                            <Badge variant="outline" className="text-[10px] border-blue-200 text-blue-700 bg-white">Manual</Badge>
                                          )}
                                          {isVisit && (
                                            <span className="text-xs text-muted-foreground flex items-center gap-1">
                                              <Clock className="w-3 h-3" /> {timeRange}
                                            </span>
                                          )}
                                          {!isManual && (
                                            <div className="flex items-center gap-1.5">
                                              {(() => {
                                                const geoStatus = isVisit ? (visit?.addresses?.geocoding_status || 'unknown') : 'completed';
                                                const geoSource = wp.geo_source;
                                                const { label, color } = getGeoStatusLabel(geoStatus, geoSource);
                                                return (
                                                  <div className={`flex items-center gap-1 px-1.5 py-0.5 rounded border text-[10px] font-medium ${color}`}>
                                                    {getGeoStatusIcon(geoStatus, geoSource)}
                                                    {label}
                                                  </div>
                                                );
                                              })()}
                                            </div>
                                          )}
                                        </div>
                                      </div>

                                      <div className="flex items-center gap-1">
                                        {isEditing && routeDetails.route.status !== 'LOCKED' && (
                                          <>
                                            <Button variant="ghost" size="icon" className="h-8 w-8" onClick={() => handleMove(wp.id, 'up')} disabled={displayNum === 1}>
                                              <ArrowUp className="w-4 h-4" />
                                            </Button>
                                            <Button variant="ghost" size="icon" className="h-8 w-8" onClick={() => handleMove(wp.id, 'down')} disabled={displayNum === activeWps.length}>
                                              <ArrowDown className="w-4 h-4" />
                                            </Button>
                                            {(isVisit || isManual) && (
                                              <>
                                                {isVisit && canFixGeo && (
                                                  <Button variant="ghost" size="icon" className="h-8 w-8 text-blue-500" onClick={() => {
                                                    setSelectedWaypoint(wp);
                                                    setNewLat(wp.snapshot_latitude?.toString() || "");
                                                    setNewLng(wp.snapshot_longitude?.toString() || "");
                                                    setGeoModalOpen(true);
                                                  }}>
                                                    <Edit2 className="w-4 h-4" />
                                                  </Button>
                                                )}
                                                {canExcludeWp && (
                                                  <Button variant="ghost" size="icon" className="h-8 w-8 text-red-500" onClick={async () => {
                                                    if (denyIfReadOnly()) return;
                                                    if (confirm("Deseja excluir este ponto da rota? Será necessário recalcular a quilometragem.")) {
                                                      try {
                                                        await excludeWpFn({ data: { waypointId: wp.id, reason: "Exclusão manual supervisor" } });
                                                        toast.success("Ponto excluído. Clique em Recalcular para atualizar o KM.");
                                                        handleOpenRoute(selectedRoute, routeDetails.route.technician_id);
                                                      } catch (e: any) {
                                                        toast.error(e?.message || "Falha ao excluir ponto.");
                                                      }
                                                    }
                                                  }}>
                                                    <Trash2 className="w-4 h-4" />
                                                  </Button>
                                                )}
                                              </>

                                            )}
                                          </>
                                        )}
                                      </div>
                                    </div>

                                    <div className="text-[11px] text-slate-600 leading-tight">
                                      <span className="font-medium">Endereço:</span> {fullAddress}
                                    </div>

                                    {isVisit && visit?.cod_summary && (
                                      <div className="text-[11px] text-slate-500">
                                        <span className="font-medium">Código de baixa:</span> {visit.cod_summary}
                                      </div>
                                    )}

                                    {!isVisit && !isManual && (
                                      <div className="text-[10px] text-muted-foreground italic">
                                        Lat: {wp.snapshot_latitude?.toFixed(5)}, Lng: {wp.snapshot_longitude?.toFixed(5)}
                                      </div>
                                    )}
                                  </div>
                                );
                              })}
                            </div>
                          </div>

                          {excludedWps.length > 0 && (
                            <details className="border-t bg-slate-50/60">
                              <summary className="cursor-pointer px-3 py-2 text-[11px] font-semibold text-slate-600 uppercase tracking-wide hover:bg-slate-100">
                                Itens removidos da rota ({excludedWps.length}) — não entram no cálculo
                              </summary>
                              <div className="divide-y">
                                {excludedWps.map((wp: any) => {
                                  const visit = wp.operational_visits;
                                  const isVisit = wp.waypoint_type === 'VISIT';
                                  const isManual = wp.waypoint_type === 'MANUAL_STOP';
                                  const label = isVisit
                                    ? `Contrato: ${visit?.contract_number || 'S/N'}`
                                    : isManual
                                      ? `Parada: ${(visit?.stop_reason || 'MANUAL').replace(/_/g, ' ')}`
                                      : wp.waypoint_type;
                                  return (
                                    <div key={wp.id} className="p-3 opacity-60">
                                      <div className="flex items-center justify-between gap-2">
                                        <div className="text-xs font-medium text-slate-700 line-through">{label}</div>
                                        <Badge variant="outline" className="text-[10px] border-red-200 text-red-600 bg-white">Excluído</Badge>
                                      </div>
                                      <div className="text-[11px] text-slate-500 mt-0.5 line-through">
                                        {visit?.destination_address || visit?.normalized_address || '---'}
                                      </div>
                                      {wp.exclusion_reason && (
                                        <div className="text-[10px] text-slate-500 mt-0.5">
                                          <span className="font-semibold">Motivo:</span> {wp.exclusion_reason}
                                        </div>
                                      )}
                                    </div>
                                  );
                                })}
                              </div>
                            </details>
                          )}
                        </>
                      );
                    })()}
                  </CardContent>
                </Card>
              </div>


              {/* Resumo e Aprovação — full width */}
              <Card className="rounded-2xl border-border/60 shadow-sm">

                  <CardHeader className="py-3 border-b border-border/60">
                    <CardTitle className="text-[14px] font-semibold">Resumo e Aprovação</CardTitle>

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
                        <span className="font-bold">
                          {routeDetails.route.status === 'READY_FOR_CALCULATION' 
                            ? "---" 
                            : (routeDetails.route.total_km?.toFixed(2) || 0) + " km"}
                        </span>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Visitas:</span>
                        <span className="font-bold">
                          {routeDetails.waypoints.filter((wp: any) => wp.waypoint_type === 'VISIT' && !wp.is_excluded).length}/
                          {routeDetails.route.total_visits_found || routeDetails.waypoints.filter((wp: any) => wp.waypoint_type === 'VISIT' && !wp.is_excluded).length}
                        </span>
                      </div>
                      <div className="flex justify-between text-xs">
                        <span className="text-muted-foreground">Ignoradas/Falhas:</span>
                        <span className="font-bold text-orange-600">
                          {Math.max(0, (routeDetails.route.total_visits_found || 0) - routeDetails.waypoints.filter((wp: any) => wp.waypoint_type === 'VISIT' && !wp.is_excluded).length)}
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
                          {canReopen ? (
                            <Button variant="link" size="sm" className="text-blue-600 h-auto p-0" onClick={() => setReopenModalOpen(true)}>
                              Reabrir Rota
                            </Button>
                          ) : (
                            <p className="text-[10px] text-muted-foreground italic">
                              {readOnly ? READ_ONLY_MESSAGE : REOPEN_BLOCKED_MESSAGE}
                            </p>
                          )}
                        </div>
                      ) : readOnly ? (
                        <div className="rounded border bg-slate-50 p-3 text-center text-xs text-muted-foreground">
                          {READ_ONLY_MESSAGE}
                        </div>
                      ) : (
                        <>
                          {isEditing ? (
                            <>
                              <Button
                                className="w-full flex items-center gap-2"
                                variant="outline"
                                onClick={() => {
                                  if (routeDetails?.route?.status === 'LOCKED') {
                                    toast.error("Rota bloqueada. Reabra a rota antes de adicionar paradas.");
                                    return;
                                  }
                                  if (!canAddStop) { toast.error("Sem permissão para adicionar paradas."); return; }
                                  setStopModalOpen(true);
                                }}
                                disabled={routeDetails?.route?.status === 'LOCKED' || !canAddStop}
                                title={!canAddStop ? "Seu perfil não pode adicionar paradas." : undefined}
                              >
                                <PlusCircle className="w-4 h-4" /> Adicionar Parada
                              </Button>
                              <Button
                                className="w-full flex items-center gap-2 bg-blue-600 hover:bg-blue-700 text-white"
                                onClick={async () => {
                                  if (pendingReorder) {
                                    await handleSaveReorder();
                                  } else {
                                    setIsEditing(false);
                                  }
                                }}
                                disabled={savingReorder || (pendingReorder && !canEditSeq)}
                              >
                                <Save className="w-4 h-4" />
                                {savingReorder
                                  ? "Salvando..."
                                  : pendingReorder
                                    ? "Salvar Alterações"
                                    : "Concluir Edição"}
                              </Button>
                              {pendingReorder && (
                                <p className="text-[10px] text-amber-600 text-center">
                                  Sequência alterada — clique em Salvar para persistir. Depois recalcule o KM.
                                </p>
                              )}
                              <Button className="w-full flex items-center gap-2" variant="ghost" onClick={handleCancelEdit}>
                                <X className="w-4 h-4" /> Cancelar Edição
                              </Button>
                            </>

                          ) : (
                            <>
                              {(() => {
                                const needsRecalc =
                                  routeDetails.route.status === 'READY_FOR_CALCULATION' ||
                                  !routeDetails.route.calculated_distance_meters ||
                                  routeDetails.route.calculated_distance_meters <= 0 ||
                                  !routeDetails.route.route_geometry;
                                return (
                                  <Button
                                    className="w-full bg-green-600 hover:bg-green-700"
                                    onClick={handleApprove}
                                    disabled={needsRecalc || !canApprove}
                                    title={!canApprove ? "Seu perfil não pode aprovar rotas." : (needsRecalc ? "Recalcule a rota antes de aprovar." : undefined)}
                                  >
                                    {needsRecalc ? "Recalcule antes de aprovar" : "Aprovar Rota"}
                                  </Button>
                                );
                              })()}
                              <Button
                                className="w-full"
                                variant="outline"
                                onClick={() => setIsEditing(true)}
                                disabled={!canEditAny}
                                title={!canEditAny ? "Seu perfil não pode editar a rota." : undefined}
                              >
                                Editar Rota
                              </Button>
                            </>
                          )}
                          <p className="text-[9px] text-muted-foreground text-center">
                            Ao aprovar, a rota será bloqueada para futuras alterações e o KM será registrado para pagamento.
                          </p>
                        </>
                      )}

                    </div>
                  </CardContent>
                </Card>


              {/* Modais de Edição */}
              <Dialog open={geoModalOpen} onOpenChange={setGeoModalOpen}>
                <DialogContent>
                  <DialogHeader>
                    <DialogTitle>Corrigir GEO</DialogTitle>
                    <DialogDescription>Ajuste as coordenadas para este ponto da rota.</DialogDescription>
                  </DialogHeader>
                  <div className="space-y-4 py-4">
                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Endereço Atual</label>
                      <p className="text-sm border p-2 bg-slate-50 rounded">
                        {selectedWaypoint?.operational_visits?.normalized_address || 'Endereço base'}
                      </p>
                    </div>
                    <div className="grid grid-cols-2 gap-4">
                      <div className="space-y-1">
                        <label className="text-xs font-bold uppercase text-muted-foreground">Nova Latitude</label>
                        <Input value={newLat} onChange={(e) => setNewLat(e.target.value)} placeholder="-1.2345" />
                      </div>
                      <div className="space-y-1">
                        <label className="text-xs font-bold uppercase text-muted-foreground">Nova Longitude</label>
                        <Input value={newLng} onChange={(e) => setNewLng(e.target.value)} placeholder="-48.1234" />
                      </div>
                    </div>
                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Motivo da Correção</label>
                      <Input value={correctionReason} onChange={(e) => setCorrectionReason(e.target.value)} placeholder="Ex: GPS incorreto no app" />
                    </div>
                  </div>
                  <DialogFooter>
                    <Button variant="ghost" onClick={() => setGeoModalOpen(false)}>Cancelar</Button>
                    <Button onClick={handleUpdateGeo}>Salvar Correção</Button>
                  </DialogFooter>
                </DialogContent>
              </Dialog>

              <Dialog open={stopModalOpen} onOpenChange={setStopModalOpen}>
                <DialogContent>
                  <DialogHeader>
                    <DialogTitle>Adicionar Parada Manual</DialogTitle>
                  </DialogHeader>
                  <form onSubmit={handleAddStop} className="space-y-4 py-4">
                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Tipo da Parada</label>
                      <select 
                        className="w-full border rounded p-2 text-sm"
                        value={stopType}
                        onChange={(e) => {
                          const v = e.target.value;
                          setStopType(v);
                          if (v === 'RETORNO_A_BASE') {
                            setStopAddress(RETURN_BASE_ADDRESS);
                            setStopLat(RETURN_BASE_LAT);
                            setStopLng(RETURN_BASE_LNG);
                          }
                        }}
                      >
                        <option value="APOIO_A_OUTRO_TECNICO">APOIO A OUTRO TÉCNICO</option>
                        <option value="RETORNO_A_BASE">RETORNO A BASE</option>
                        <option value="BUSCA_DE_MATERIAL">BUSCA DE MATERIAL</option>
                        <option value="ALMOCO">ALMOÇO</option>
                        <option value="REUNIAO">REUNIÃO</option>
                        <option value="APOIO_OPERACIONAL">APOIO OPERACIONAL</option>
                        <option value="ATIVIDADE_DESATRIBUIDA">ATIVIDADE DESATRIBUÍDA</option>
                        <option value="ATIVIDADE_FORA_TOA">ATIVIDADE FORA TOA</option>
                        <option value="CORRECAO_DE_GEO">CORREÇÃO DE GEO</option>
                        <option value="OUTROS">OUTROS</option>

                      </select>
                      {stopType === 'RETORNO_A_BASE' && (
                        <p className="text-[11px] text-blue-700 bg-blue-50 border border-blue-100 rounded px-2 py-1 mt-1">
                          Endereço preenchido automaticamente para Retorno à Base. Você pode ajustar se necessário.
                        </p>
                      )}
                    </div>

                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Inserir após</label>
                      <select
                        className="w-full border rounded p-2 text-sm"
                        value={stopInsertAfter}
                        onChange={(e) => setStopInsertAfter(e.target.value)}
                      >
                        {(routeDetails?.waypoints || [])
                          .filter((w: any) => w.waypoint_type !== 'BASE_END')
                          .map((w: any) => {
                            const visit = w.operational_visits;
                            let label = '';
                            if (w.waypoint_type === 'BASE_START') label = `${w.sequence_number}. Base Início`;
                            else if (w.waypoint_type === 'MANUAL_STOP') label = `${w.sequence_number}. Parada — ${(visit?.stop_reason || 'MANUAL').replace(/_/g, ' ')}`;
                            else label = `${w.sequence_number}. Contrato ${visit?.contract_number || 'S/N'}${visit?.start_time ? ' — ' + visit.start_time.substring(0,5) : ''}`;
                            return (
                              <option key={w.id} value={w.id}>{label}</option>
                            );
                          })}
                        <option value="__BEFORE_BASE_END__">Antes da Base Fim (final da rota)</option>
                      </select>
                      <p className="text-[11px] text-muted-foreground">
                        A Base Início e a Base Fim permanecem fixas. A parada manual é inserida entre elas.
                      </p>
                    </div>

                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Endereço</label>
                      <Input value={stopAddress} onChange={(e) => setStopAddress(e.target.value)} placeholder="Endereço aproximado" />
                    </div>
                    <div className="grid grid-cols-2 gap-4">
                      <div className="space-y-1">
                        <label className="text-xs font-bold uppercase text-muted-foreground">Latitude</label>
                        <Input value={stopLat} onChange={(e) => setStopLat(e.target.value)} />
                      </div>
                      <div className="space-y-1">
                        <label className="text-xs font-bold uppercase text-muted-foreground">Longitude</label>
                        <Input value={stopLng} onChange={(e) => setStopLng(e.target.value)} />
                      </div>
                    </div>
                    <div className="space-y-1">
                      <label className="text-xs font-bold uppercase text-muted-foreground">Observação</label>
                      <Input value={stopNotes} onChange={(e) => setStopNotes(e.target.value)} />
                    </div>
                    <DialogFooter>
                      <Button type="button" variant="ghost" onClick={() => setStopModalOpen(false)}>Cancelar</Button>
                      <Button type="button" onClick={() => void handleAddStop()} disabled={addingStop}>
                        {addingStop ? "Adicionando..." : "Adicionar Parada"}
                      </Button>
                    </DialogFooter>
                  </form>
                </DialogContent>
              </Dialog>

              <Dialog open={reopenModalOpen} onOpenChange={setReopenModalOpen}>
                <DialogContent>
                  <DialogHeader>
                    <DialogTitle>Reabrir Rota</DialogTitle>
                    <DialogDescription>A rota deixará de estar bloqueada. Informe o motivo.</DialogDescription>
                  </DialogHeader>
                  <div className="py-4">
                    <label className="text-xs font-bold uppercase text-muted-foreground">Motivo da Reabertura</label>
                    <Input value={reopenReason} onChange={(e) => setReopenReason(e.target.value)} placeholder="Ex: Necessário ajuste em visita X" />
                  </div>
                  <DialogFooter>
                    <Button variant="ghost" onClick={() => setReopenModalOpen(false)}>Cancelar</Button>
                    <Button onClick={handleReopen}>Reabrir para Edição</Button>
                  </DialogFooter>
                </DialogContent>
              </Dialog>

            </>
          )}
        </div>
      </div>
    </AppShell>
  );
}
