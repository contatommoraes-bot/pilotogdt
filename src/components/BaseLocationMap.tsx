import { useEffect } from "react";
import { MapContainer, TileLayer, Marker, useMap } from "react-leaflet";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import icon from "leaflet/dist/images/marker-icon.png";
import iconShadow from "leaflet/dist/images/marker-shadow.png";

const DefaultIcon = L.icon({
  iconUrl: icon,
  shadowUrl: iconShadow,
  iconSize: [25, 41],
  iconAnchor: [12, 41],
});
L.Marker.prototype.options.icon = DefaultIcon;

const baseIcon = (status: "manual" | "auto") =>
  L.divIcon({
    className: "custom-base-icon",
    html: `<div style="background:${
      status === "manual" ? "#8b5cf6" : "#4f46e5"
    };width:24px;height:24px;border-radius:50%;border:3px solid white;box-shadow:0 2px 6px rgba(0,0,0,.35)"></div>`,
    iconSize: [24, 24],
    iconAnchor: [12, 12],
  });

function Recenter({ lat, lng }: { lat: number; lng: number }) {
  const map = useMap();
  useEffect(() => {
    map.setView([lat, lng], 15, { animate: true });
  }, [lat, lng, map]);
  return null;
}

type Props = {
  lat?: number | null;
  lng?: number | null;
  status?: "manual" | "auto";
  height?: number;
};

// Default center: Belém / região operacional
const FALLBACK: [number, number] = [-1.45, -48.5];

export function BaseLocationMap({ lat, lng, status = "auto", height = 320 }: Props) {
  const hasCoords =
    typeof lat === "number" &&
    typeof lng === "number" &&
    !Number.isNaN(lat) &&
    !Number.isNaN(lng);
  const center: [number, number] = hasCoords ? [lat!, lng!] : FALLBACK;
  const zoom = hasCoords ? 15 : 10;

  return (
    <div
      className="w-full overflow-hidden rounded-xl border border-border relative z-0"
      style={{ height }}
    >
      <MapContainer
        center={center}
        zoom={zoom}
        style={{ height: "100%", width: "100%" }}
        scrollWheelZoom={true}
      >
        <TileLayer
          attribution='&copy; OpenStreetMap'
          url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png"
        />
        {hasCoords && (
          <>
            <Recenter lat={lat!} lng={lng!} />
            <Marker position={[lat!, lng!]} icon={baseIcon(status)} />
          </>
        )}
      </MapContainer>
    </div>
  );
}
