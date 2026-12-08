import { useState, useEffect, useRef } from 'react';
import * as Notifications from 'expo-notifications';
import * as Device from 'expo-device';
import { Platform } from 'react-native';
import { supabase } from '../lib/supabase';
import appConfig from '../app.json';

const IS_WEB = Platform.OS === 'web';
const EAS_PROJECT_ID = appConfig?.expo?.extra?.eas?.projectId;

// Native uniquement : afficher la notif même si l'app est au premier plan
if (!IS_WEB) {
  try {
    Notifications.setNotificationHandler({
      handleNotification: async () => ({
        shouldShowBanner: true,
        shouldShowList:   true,
        shouldPlaySound:  true,
        shouldSetBadge:   true,
      }),
    });
  } catch {}
}

// onOuvrir(data) : appelé quand l'utilisateur touche une notification (data envoyée par la base :
// { type: 'demande' | 'reponse' | 'message' | 'journal', garde_id?, conv_id? }).
export function useNotifications(userId, onOuvrir) {
  const [expoPushToken, setExpoPushToken] = useState(null);
  const responseListener = useRef();
  const onOuvrirRef      = useRef(onOuvrir);
  onOuvrirRef.current    = onOuvrir;

  useEffect(() => {
    if (IS_WEB || !userId) return; // expo-notifications non supporté sur web

    registerForPushNotificationsAsync(userId)
      .then(token => { if (token) setExpoPushToken(token); })
      .catch(() => {});

    const ouvrir = (response) => {
      const data = response?.notification?.request?.content?.data;
      if (data?.type) onOuvrirRef.current?.(data);
    };
    try {
      responseListener.current = Notifications.addNotificationResponseReceivedListener(ouvrir);
      // App lancée en touchant une notification alors qu'elle était fermée
      Notifications.getLastNotificationResponseAsync().then(ouvrir).catch(() => {});
    } catch {}

    return () => {
      try { responseListener.current?.remove(); } catch {}
    };
  }, [userId]);

  return { expoPushToken };
}

async function registerForPushNotificationsAsync(userId) {
  if (!Device.isDevice) return null;

  let finalStatus = 'undetermined';
  try {
    const { status: existing } = await Notifications.getPermissionsAsync();
    finalStatus = existing;
    if (existing !== 'granted') {
      const { status } = await Notifications.requestPermissionsAsync();
      finalStatus = status;
    }
  } catch { return null; }

  if (finalStatus !== 'granted') return null;

  if (Platform.OS === 'android') {
    await Notifications.setNotificationChannelAsync('pawwatch', {
      name: 'PawWatch',
      importance: Notifications.AndroidImportance.MAX,
      vibrationPattern: [0, 250, 250, 250],
      lightColor: '#C1714A',
    });
  }

  try {
    const { data: token } = await Notifications.getExpoPushTokenAsync(
      EAS_PROJECT_ID ? { projectId: EAS_PROJECT_ID } : undefined,
    );
    if (userId && token) {
      const { error } = await supabase.from('users').update({ push_token: token }).eq('id', userId);
      if (error) console.warn('[push_token]', error.message);
    }
    return token;
  } catch (e) {
    // Android + Expo Go (SDK 53+) : notifications push indisponibles, il faut un build de développement
    console.warn('[notifications push]', e?.message ?? e);
    return null;
  }
}

// ─── Notification locale immédiate ───────────────────────────────
export async function sendLocalNotification({ title, body }) {
  if (IS_WEB) {
    // Fallback : API Notification du navigateur
    if (typeof Notification === 'undefined') return;
    if (Notification.permission === 'default') {
      await Notification.requestPermission().catch(() => {});
    }
    if (Notification.permission === 'granted') {
      try { new Notification(title, { body, icon: '/assets/logo.a556ee6608e4a92b8c5e983ad71eecf2.png' }); } catch {}
    }
    return;
  }
  try {
    await Notifications.scheduleNotificationAsync({
      content: { title, body, sound: true },
      trigger: null,
    });
  } catch {}
}

// ─── Rappel quotidien à 20h (natif uniquement) ───────────────────
export async function scheduleJournalReminder(gardienName) {
  if (IS_WEB) return; // Notifications planifiées impossibles sans Service Worker sur web
  try {
    await Notifications.cancelAllScheduledNotificationsAsync();
    await Notifications.scheduleNotificationAsync({
      content: {
        title: '🐾 Journal non rempli',
        body:  `${gardienName}, le journal de ce soir n'a pas encore été envoyé.`,
        data:  { screen: 'JournalForm' },
      },
      trigger: {
        type:   Notifications.SchedulableTriggerInputTypes.DAILY,
        hour:   20,
        minute: 0,
      },
    });
  } catch {}
}
