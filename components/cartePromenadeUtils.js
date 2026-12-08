// components/cartePromenadeUtils.js — journaux.promenade_coords est enregistré au format "lat,lon"
export function parseCoords(coords) {
  if (!coords) return null;
  const [lat, lon] = String(coords).split(',').map(Number);
  if (!Number.isFinite(lat) || !Number.isFinite(lon)) return null;
  return { latitude: lat, longitude: lon };
}

export const lienMaps = ({ latitude, longitude }) =>
  `https://www.google.com/maps/search/?api=1&query=${latitude},${longitude}`;
