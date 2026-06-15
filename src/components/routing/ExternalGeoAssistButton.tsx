import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
  DialogFooter,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Badge } from "@/components/ui/badge";
import { Globe, Copy, ExternalLink, AlertTriangle, Loader2 } from "lucide-react";
import { toast } from "sonner";
import { updateAddressGeocoding } from "@/lib/api/geocoding.functions";

/**
 * Flag de ativação do recurso experimental.
 * Para desativar, basta setar como false (o botão deixa de renderizar).
 */
export const ENABLE_EXPERIMENTAL_EXTERNAL_GEO_ASSIST = true;

// Área operacional (mesma usada no backend)
const AREA = { latMin: -1.70, latMax: -1.00, lngMin: -48.80, lngMax: -48.20 };

interface Props {
  addressId: string;
  fullAddress: string;
  onSaved?: () => void | Promise<void>;
}

export function ExternalGeoAssistButton({ addressId, fullAddress, onSaved }: Props) {
  const [open, setOpen] = useState(false);
  const [lat, setLat] = useState("");
  const [lng, setLng] = useState("");
  const [source, setSource] = useState("Pesquisa manual externa");
  const [note, setNote] = useState(
    "Coordenada informada manualmente pelo operador após consulta externa."
  );
  const [saving, setSaving] = useState(false);
  const updateGeoFn = useServerFn(updateAddressGeocoding);

  if (!ENABLE_EXPERIMENTAL_EXTERNAL_GEO_ASSIST) return null;

  const query = `${fullAddress} coordenada`;

  const copySearchQuery = async () => {
    try {
      await navigator.clipboard.writeText(query);
      toast.success(
        "Busca copiada. Cole no navegador, Google Maps ou outra ferramenta externa para localizar a coordenada manualmente."
      );
    } catch {
      toast.error("Não foi possível copiar.");
    }
  };

  const handleSave = async () => {
    const la = parseFloat(lat.replace(",", "."));
    const lo = parseFloat(lng.replace(",", "."));
    if (!isFinite(la) || !isFinite(lo)) {
      toast.error("Informe latitude e longitude válidas.");
      return;
    }
    if (la < AREA.latMin || la > AREA.latMax || lo < AREA.lngMin || lo > AREA.lngMax) {
      toast.error("Coordenada fora da área operacional (Belém/Ananindeua/Marituba).");
      return;
    }
    setSaving(true);
    try {
      await updateGeoFn({
        data: {
          addressId,
          latitude: la,
          longitude: lo,
          status: "manual",
          isManual: true,
          reason: `[${source}] ${note}`,
        },
      } as any);
      toast.success("GEO manual salva.");
      setOpen(false);
      setLat(""); setLng("");
      await onSaved?.();
    } catch (e: any) {
      toast.error("Erro ao salvar: " + (e?.message || e));
    } finally {
      setSaving(false);
    }
  };

  return (
    <>
      <Button
        size="sm"
        variant="ghost"
        className="h-7 text-xs text-muted-foreground"
        onClick={() => setOpen(true)}
        title="Copiar busca externa (Experimental)"
      >
        <Copy className="w-3 h-3 mr-1" />
        Copiar busca externa
      </Button>

      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="max-w-lg">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2">
              Pesquisa externa de coordenada
              <Badge variant="outline" className="text-amber-700 border-amber-300 bg-amber-50">
                Experimental
              </Badge>
            </DialogTitle>
            <DialogDescription>
              Use uma busca externa para localizar a coordenada e cole abaixo. Nada é capturado automaticamente.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-3 text-sm">
            <div className="rounded-md border bg-muted/40 p-2">
              <div className="text-xs text-muted-foreground mb-1">Endereço da visita</div>
              <div className="break-words">{fullAddress}</div>
            </div>

            <div className="flex flex-wrap gap-2">
              <Button size="sm" variant="outline" onClick={copyAddress}>
                <Copy className="w-3 h-3 mr-1" /> Copiar endereço
              </Button>
              <Button
                size="sm"
                variant="outline"
                onClick={() => window.open(searchUrl, "_blank", "noopener,noreferrer")}
              >
                <ExternalLink className="w-3 h-3 mr-1" /> Abrir busca externa
              </Button>
            </div>

            <div className="grid grid-cols-2 gap-2">
              <div>
                <Label className="text-xs">Latitude</Label>
                <Input value={lat} onChange={(e) => setLat(e.target.value)} placeholder="-1.4xxxx" />
              </div>
              <div>
                <Label className="text-xs">Longitude</Label>
                <Input value={lng} onChange={(e) => setLng(e.target.value)} placeholder="-48.4xxxx" />
              </div>
            </div>

            <div>
              <Label className="text-xs">Fonte da correção</Label>
              <Input value={source} onChange={(e) => setSource(e.target.value)} />
            </div>

            <div>
              <Label className="text-xs">Observação</Label>
              <Textarea value={note} onChange={(e) => setNote(e.target.value)} rows={2} />
            </div>

            <div className="flex items-start gap-2 text-xs text-amber-800 bg-amber-50 border border-amber-200 rounded-md p-2">
              <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
              <span>
                Recurso experimental. Confira a coordenada antes de salvar — ela será gravada como GEO manual e usada no cálculo da rota.
              </span>
            </div>
          </div>

          <DialogFooter>
            <Button variant="ghost" onClick={() => setOpen(false)} disabled={saving}>
              Cancelar
            </Button>
            <Button onClick={handleSave} disabled={saving}>
              {saving && <Loader2 className="w-3 h-3 mr-1 animate-spin" />}
              Salvar GEO Manual
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
