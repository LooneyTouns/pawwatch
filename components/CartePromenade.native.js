// components/CartePromenade.native.js — position enregistrée avec le journal (mobile)
import React from 'react';
import { View, Text, TouchableOpacity, StyleSheet, Linking } from 'react-native';
import MapView, { Marker } from 'react-native-maps';
import { COLORS, FONTS, RADIUS } from '../lib/theme';
import { parseCoords, lienMaps } from './cartePromenadeUtils';

export default function CartePromenade({ coords }) {
  const point = parseCoords(coords);
  if (!point) return null;
  const region = { ...point, latitudeDelta: 0.008, longitudeDelta: 0.008 };
  return (
    <View style={st.wrap}>
      <MapView style={st.carte} initialRegion={region} liteMode scrollEnabled={false} zoomEnabled={false} pitchEnabled={false} rotateEnabled={false}>
        <Marker coordinate={point} title="Promenade" />
      </MapView>
      <View style={st.pied}>
        <Text style={st.legende}>📍 Position du pawsitter à l'envoi du journal</Text>
        <TouchableOpacity onPress={() => Linking.openURL(lienMaps(point))} hitSlop={8}>
          <Text style={st.lien}>Ouvrir dans Maps</Text>
        </TouchableOpacity>
      </View>
    </View>
  );
}

const st = StyleSheet.create({
  wrap:    { borderRadius: RADIUS.md, overflow: 'hidden', borderWidth: 1, borderColor: COLORS.border, marginBottom: 12 },
  carte:   { width: '100%', height: 140 },
  pied:    { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8, padding: 10, backgroundColor: COLORS.white },
  legende: { flex: 1, fontSize: 12, color: COLORS.muted },
  lien:    { fontSize: 12, ...FONTS.bold, color: COLORS.moss },
});
