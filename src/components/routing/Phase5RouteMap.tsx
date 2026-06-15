import React, { useEffect } from 'react';
import { MapContainer, TileLayer, Marker, Popup, Polyline, useMap } from 'react-leaflet';
import L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import polyline from 'polyline';

// Fix for default marker icons in Leaflet with Webpack/Vite
import icon from 'leaflet/dist/images/marker-icon.png';
import iconShadow from 'leaflet/dist/images/marker-shadow.png';

let DefaultIcon = L.icon({
    iconUrl: icon,
    shadowUrl: iconShadow,
    iconSize: [25, 41],
    iconAnchor: [12, 41]
});

L.Marker.prototype.options.icon = DefaultIcon;

// Custom icons
const getIcon = (type: string, status: string, number: number) => {
    let color = '#3b82f6'; // blue (success)
    
    if (type === 'base') {
        color = '#4f46e5'; // indigo
    } else if (status === 'manual') {
        color = '#8b5cf6'; // purple
    } else if (status === 'failed') {
        color = '#ef4444'; // red
    } else if (status === 'GEO_SUSPEITA') {
        color = '#f59e0b'; // amber
    }
    
    return L.divIcon({
        className: 'custom-div-icon',
        html: `<div style="background-color: ${color}; width: 28px; height: 28px; border-radius: 50%; border: 2px solid white; display: flex; align-items: center; justify-content: center; color: white; font-weight: bold; font-size: 11px; box-shadow: 0 2px 4px rgba(0,0,0,0.3);">${number}</div>`,
        iconSize: [28, 28],
        iconAnchor: [14, 14]
    });
};

interface Phase5RouteMapProps {
    points: any[];
    geometry?: string;
}

function ChangeView({ bounds }: { bounds: L.LatLngBoundsExpression }) {
    const map = useMap();
    useEffect(() => {
        if (bounds) {
            map.fitBounds(bounds, { padding: [50, 50] });
        }
    }, [bounds, map]);
    return null;
}

export const Phase5RouteMap: React.FC<Phase5RouteMapProps> = ({ points, geometry }) => {
    const validPoints = points.filter(p => p.lat && p.lng && p.lat !== 0);
    
    if (validPoints.length === 0) {
        return (
            <div className="h-[400px] bg-slate-100 flex items-center justify-center rounded-lg border border-dashed border-slate-300">
                <p className="text-muted-foreground">Nenhum ponto com coordenadas válidas para exibir no mapa.</p>
            </div>
        );
    }

    const bounds = L.latLngBounds(validPoints.map(p => [p.lat, p.lng]));
    
    let decodedPath: [number, number][] = [];
    if (geometry) {
        decodedPath = polyline.decode(geometry) as [number, number][];
    }
    // Sem geometry => não desenhamos linha alguma. Mostrar apenas marcadores
    // para deixar claro que a rota ainda não foi calculada via OSRM.

    return (
        <div className="h-[500px] w-full rounded-lg overflow-hidden border shadow-sm relative z-0">
            <MapContainer 
                bounds={bounds} 
                style={{ height: '100%', width: '100%' }}
                scrollWheelZoom={true}
            >
                <TileLayer
                    attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
                    url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
                />
                
                <ChangeView bounds={bounds} />

                {points.map((point, idx) => (
                    point.lat && point.lng && point.lat !== 0 ? (
                        <Marker 
                            key={idx} 
                            position={[point.lat, point.lng]}
                            icon={getIcon(point.type, point.status, point.sequence_number || idx + 1)}
                        >
                            <Popup>
                                <div className="text-xs space-y-1 min-w-[250px]">
                                    <p className="font-bold text-sm border-b pb-1 mb-1 flex items-center justify-between">
                                      <span>{point.sequence_number ? `${point.sequence_number} - ` : ''}{point.label}</span>
                                      <span className={`text-[9px] px-1 rounded ${point.type === 'base' ? 'bg-indigo-100 text-indigo-700' : 'bg-slate-100 text-slate-700'}`}>
                                        {point.type?.toUpperCase()}
                                      </span>
                                    </p>
                                    <p><strong>Técnico:</strong> {point.technician}</p>
                                    <p className="text-slate-600"><strong>Endereço Original:</strong> {point.original_address}</p>
                                    <p className="text-blue-600 italic"><strong>Query Usada:</strong> {point.audit_query || 'N/A'}</p>
                                    <p><strong>Geocodificação (Display):</strong> {point.geocoding_address || 'N/A'}</p>
                                    <div className="grid grid-cols-2 gap-1 py-1 bg-slate-50 border rounded px-1">
                                      <p className="text-[10px]"><strong>Excel:</strong> {point.city_excel || 'N/A'}</p>
                                      <p className="text-[10px]"><strong>Nominatim:</strong> {point.nominatim_city || 'N/A'}</p>
                                    </div>
                                    <p><strong>Status:</strong> <span className={`font-bold ${point.status === 'failed' ? 'text-red-500' : point.status === 'GEO_SUSPEITA' ? 'text-amber-500' : 'text-green-600'}`}>{point.status}</span></p>
                                    <p><strong>Provider:</strong> {point.provider}</p>
                                    <p className="font-mono text-[10px]"><strong>Coords:</strong> {point.lat.toFixed(6)}, {point.lng.toFixed(6)}</p>
                                    
                                    {point.status === 'GEO_SUSPEITA' && (
                                        <div className="mt-2 p-1 bg-amber-50 border border-amber-200 text-amber-700 rounded text-[10px] font-bold">
                                            ⚠️ Divergência de Cidade Detectada!
                                        </div>
                                    )}
                                    
                                    {point.nominatim_details && (
                                      <div className="mt-2 pt-1 border-t text-[9px] text-slate-500">
                                        <strong>Nominatim Details:</strong>
                                        <ul className="list-disc pl-3">
                                          {Object.entries(point.nominatim_details).map(([key, val]) => (
                                            <li key={key}>{key}: {String(val)}</li>
                                          ))}
                                        </ul>
                                      </div>
                                    )}
                                </div>
                            </Popup>
                        </Marker>
                    ) : null
                ))}

                {geometry && decodedPath.length > 1 && (
                    <Polyline
                        positions={decodedPath}
                        color="#3b82f6"
                        weight={4}
                        opacity={0.6}
                    />
                )}
            </MapContainer>
        </div>
    );
};
