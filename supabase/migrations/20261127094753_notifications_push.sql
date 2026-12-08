-- Notifications push envoyées par la base via le service Expo, même app fermée.
-- pg_net fait l'appel HTTP de façon asynchrone : il ne ralentit ni ne bloque la transaction.
CREATE EXTENSION IF NOT EXISTS pg_net;

-- Envoi d'une notification à un utilisateur (jeton dans users.push_token).
-- Non exécutable depuis l'app : seuls les déclencheurs ci-dessous l'appellent.
CREATE OR REPLACE FUNCTION public.envoyer_push(destinataire uuid, titre text, corps text, donnees jsonb DEFAULT '{}'::jsonb)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  jeton text;
BEGIN
  IF destinataire IS NULL THEN RETURN; END IF;
  SELECT push_token INTO jeton FROM public.users WHERE id = destinataire;
  IF jeton IS NULL OR jeton NOT LIKE 'ExponentPushToken%' THEN RETURN; END IF;

  PERFORM net.http_post(
    url     := 'https://exp.host/--/api/v2/push/send',
    body    := jsonb_build_object(
                 'to', jeton, 'title', titre, 'body', corps, 'data', donnees,
                 'sound', 'default', 'channelId', 'pawwatch'),
    headers := '{"Content-Type": "application/json", "Accept": "application/json"}'::jsonb
  );
EXCEPTION WHEN OTHERS THEN
  -- Une notification ratée ne doit jamais faire échouer l'action de l'utilisateur
  RAISE WARNING 'envoyer_push(%): %', destinataire, SQLERRM;
END;
$$;
REVOKE ALL ON FUNCTION public.envoyer_push(uuid, text, text, jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.periode_garde(debut date, fin date)
  RETURNS text
  LANGUAGE sql
  IMMUTABLE
AS $$
  SELECT to_char(debut, 'DD/MM') || CASE WHEN fin IS DISTINCT FROM debut THEN ' au ' || to_char(fin, 'DD/MM') ELSE '' END;
$$;

-- ── Gardes : demande reçue, acceptée, refusée, annulée ──
CREATE OR REPLACE FUNCTION public.notifier_garde()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  nom_proprio text;
  nom_gardien text;
  periode     text := public.periode_garde(NEW.date_debut, NEW.date_fin);
BEGIN
  SELECT nom INTO nom_proprio FROM public.users WHERE id = NEW.proprio_id;
  SELECT nom INTO nom_gardien FROM public.users WHERE id = NEW.gardien_id;

  IF TG_OP = 'INSERT' THEN
    IF NEW.gardien_id IS NOT NULL AND NEW.statut = 'en_attente' THEN
      PERFORM public.envoyer_push(NEW.gardien_id, '📨 Nouvelle demande de garde',
        coalesce(nom_proprio, 'Un propriétaire') || ' te propose une garde du ' || periode,
        jsonb_build_object('type', 'demande', 'garde_id', NEW.id));
    END IF;
  ELSIF NEW.statut IS DISTINCT FROM OLD.statut THEN
    IF NEW.statut = 'en_cours' AND OLD.statut IN ('en_attente', 'ouverte') THEN
      PERFORM public.envoyer_push(NEW.proprio_id, '✓ Demande acceptée',
        coalesce(nom_gardien, 'Le pawsitter') || ' a accepté ta garde du ' || periode || ' 🐾',
        jsonb_build_object('type', 'reponse', 'garde_id', NEW.id));
    ELSIF NEW.statut = 'refusee' AND OLD.statut = 'en_attente' THEN
      PERFORM public.envoyer_push(NEW.proprio_id, 'Demande refusée',
        coalesce(nom_gardien, 'Le pawsitter') || ' n''est pas disponible du ' || periode
          || '. Tu peux proposer la garde à un autre pawsitter.',
        jsonb_build_object('type', 'reponse', 'garde_id', NEW.id));
    ELSIF NEW.statut = 'annulee' AND OLD.statut = 'en_attente' THEN
      PERFORM public.envoyer_push(NEW.gardien_id, 'Demande annulée',
        coalesce(nom_proprio, 'Le propriétaire') || ' a annulé sa demande de garde du ' || periode,
        jsonb_build_object('type', 'demande', 'garde_id', NEW.id));
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notifier_garde ON public.gardes;
CREATE TRIGGER trg_notifier_garde
  AFTER INSERT OR UPDATE OF statut ON public.gardes
  FOR EACH ROW EXECUTE FUNCTION public.notifier_garde();

-- ── Messages : nouveau message pour l'autre participant ──
CREATE OR REPLACE FUNCTION public.notifier_message()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  conv         public.conversations%ROWTYPE;
  destinataire uuid;
  nom_auteur   text;
BEGIN
  SELECT * INTO conv FROM public.conversations WHERE id = NEW.conv_id;
  IF NOT FOUND THEN RETURN NEW; END IF;
  destinataire := CASE WHEN NEW.from_id = conv.proprio_id THEN conv.gardien_id ELSE conv.proprio_id END;
  SELECT nom INTO nom_auteur FROM public.users WHERE id = NEW.from_id;

  PERFORM public.envoyer_push(destinataire, '💬 ' || coalesce(nom_auteur, 'Nouveau message'),
    left(NEW.text, 140),
    jsonb_build_object('type', 'message', 'conv_id', NEW.conv_id));
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notifier_message ON public.messages;
CREATE TRIGGER trg_notifier_message
  AFTER INSERT ON public.messages
  FOR EACH ROW EXECUTE FUNCTION public.notifier_message();

-- ── Journaux : journal du jour envoyé au propriétaire ──
CREATE OR REPLACE FUNCTION public.notifier_journal()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  proprio     uuid;
  nom_gardien text;
BEGIN
  SELECT g.proprio_id INTO proprio FROM public.gardes g WHERE g.id = NEW.garde_id;
  SELECT nom INTO nom_gardien FROM public.users WHERE id = NEW.gardien_id;

  PERFORM public.envoyer_push(proprio, '📋 Journal du jour ' || coalesce(NEW.humeur, '🐾'),
    coalesce(nom_gardien, 'Le pawsitter') || ' a envoyé le compte rendu de la journée.',
    jsonb_build_object('type', 'journal', 'garde_id', NEW.garde_id));
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notifier_journal ON public.journaux;
CREATE TRIGGER trg_notifier_journal
  AFTER INSERT ON public.journaux
  FOR EACH ROW EXECUTE FUNCTION public.notifier_journal();

REVOKE ALL ON FUNCTION public.notifier_garde()   FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notifier_message() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.notifier_journal() FROM PUBLIC, anon, authenticated;
