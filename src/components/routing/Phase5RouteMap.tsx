
import React, { useEffect, useState } from 'react';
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
const getIcon = (type: string, status: string) => {
    let color = '#3b82f6'; // blue (success)
    
    if (type === 'base') {
        color = '#4f46e5'; // indigo
    } else if (status === 'manual') {
        color = '#8b5cf6'; // purple
    } else if (status === 'failed') {
        color = '#ef4444'; // red
    }
    
    return L.divIcon({
        className: 'custom-div-icon',
        html: `<div style="background-color: ${color}; width: 24px; height: 24px; border-radius: 50%; border: 2px solid white; display: flex; align-items: center; justify-content: center; color: white; font-weight: bold; font-size: 10px; box-shadow: 0 2px 4px rgba(0,0,0,0.3);">${type === 'base' ? 'B' : 'V'}</div>`,
        iconSize: [24, 24],
        iconAnchor: [12, 12]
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
    } else {
        // Fallback: draw straight lines between waypoints
        decodedPath = validPoints.map(p => [p.lat, p.lng] as [number, number]);
    }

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
                            icon={getIcon(point.type, point.status)}
                        >
                            <Popup>
                                <div className="text-xs space-y-1 min-w-[200px]">
                                    <p className="font-bold text-sm border-bottom pb-1 mb-1">{point.label}</p>
                                    <p><strong>Técnico:</strong> {point.technician}</p>
                                    <p><strong>Endereço Original:</strong> {point.original_address}</p>
                                    <p><strong>Geocodificação:</strong> {point.geocoding_address || 'N/A'}</p>
                                    <p><strong>Cidade (Excel):</strong> {point.city_excel}</p>
                                    <p><strong>Cidade (Query):</strong> {point.city_geocoded || point.city_excel}</p>
                                    <p><strong>Status:</strong> <span className={`font-bold ${point.status === 'failed' ? 'text-red-500' : 'text-green-600'}`}>{point.status}</span></p>
                                    <p><strong>Provider:</strong> {point.provider}</p>
                                    <p><strong>Coords:</strong> {point.lat.toFixed(6)}, {point.lng.toFixed(6)}</p>
                                    {point.audit_query && (
                                        <div className="mt-2 pt-1 border-t text-[10px] text-slate-500 italic">
                                            <strong>Query Auditada:</strong> {point.audit_query}
                                        </div>
                                    )}
                                    {point.city_excel && point.city_geocoded && point.city_excel !== point.city_geocoded && (
                                        <div className="mt-2 p-1 bg-amber-50 border border-amber-200 text-amber-700 rounded text-[10px] font-bold">
                                            ⚠️ Cidade Divergente! Excel: {point.city_excel} | Query: {point.city_geocoded}
                                        </div>
                                    )}
                                </div>
                            </Popup>
                        </Marker>
                    ) : null
                ))}

                <Polyline 
                    positions={decodedPath} 
                    color="#3b82f6" 
                    weight={4} 
                    opacity={0.6}
                    dashArray={geometry ? "" : "10, 10"}
                />
            </MapContainer>
        </div>
    );
};
