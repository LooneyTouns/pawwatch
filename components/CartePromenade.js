// components/CartePromenade.js — version web (react-native-maps n'existe pas sur le web)
import React from 'react';
import { View, Text, TouchableOpacity, StyleSheet, Linking } from 'react-native';
import { COLORS, FONTS, RADIUS } from '../lib/theme';
import { parseCoords, lienMaps } from './cartePromenadeUtils';

export default function CartePromenade({ coords }) {
  const point = parseCoords(coords);
  if (!point) return null;
  return (
    <View style={st.pied}>
      <Text style={st.legende}>📍 Position du pawsitter à l'envoi du journal</Text>
      <TouchableOpacity onPress={() => Linking.openURL(lienMaps(point))} hitSlop={8}>
        <Text style={st.lien}>Voir sur la carte</Text>
      </TouchableOpacity>
    </View>
  );
}

const st = StyleSheet.create({
  pied:    { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8, padding: 10, borderRadius: RADIUS.md, borderWidth: 1, borderColor: COLORS.border, backgroundColor: COLORS.white, marginBottom: 12 },
  legende: { flex: 1, fontSize: 12, color: COLORS.muted },
  lien:    { fontSize: 12, ...FONTS.bold, color: COLORS.moss },
});
