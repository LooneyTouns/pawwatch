-- Quand une demande publique devient visible, les pawsitters qui proposent le service demandé
-- et se sont déclarés disponibles sur toute la période reçoivent une notification.
--
-- Une demande devient visible quand elle a au moins un animal et que toutes les fiches sont
-- complètes (cf. getDemandesOuvertes). L'app crée la garde puis lie ses animaux en deux
-- requêtes : le déclenchement se fait donc à la liaison des animaux, ou plus tard quand
-- la dernière fiche incomplète est terminée.

-- Demandes déjà annoncées : on ne prévient qu'une fois, même si la demande est modifiée.
-- Aucun accès depuis l'app.
CREATE TABLE IF NOT EXISTS public.demandes_ouvertes_notifiees (
  garde_id    uuid PRIMARY KEY REFERENCES public.gardes(id) ON DELETE CASCADE,
  notifiee_at timestamptz NOT NULL DEFAULT now(),
  nb_pawsitters integer NOT NULL DEFAULT 0
);
ALTER TABLE public.demandes_ouvertes_notifiees ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.demandes_ouvertes_notifiees FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.annoncer_demande_ouverte(p_garde_id uuid)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  g            public.gardes%ROWTYPE;
  nom_proprio  text;
  ville        text;
  services_ok  text[];
  libelle      text;
  nb_jours     integer;
  nb_animaux   integer;
  periode      text;
  pawsitter    uuid;
  nb           integer := 0;
BEGIN
  SELECT * INTO g FROM public.gardes WHERE id = p_garde_id;
  IF NOT FOUND OR g.statut <> 'ouverte' OR g.gardien_id IS NOT NULL
     OR g.date_debut IS NULL OR g.date_fin IS NULL OR g.date_fin < current_date THEN
    RETURN;
  END IF;

  -- Visible seulement si au moins un animal et toutes les fiches complètes
  SELECT count(*) INTO nb_animaux FROM public.gardes_animaux WHERE garde_id = g.id;
  IF nb_animaux = 0 OR EXISTS (
    SELECT 1 FROM public.gardes_animaux ga JOIN public.animaux a ON a.id = ga.animal_id
    WHERE ga.garde_id = g.id AND NOT a.fiche_complete
  ) THEN
    RETURN;
  END IF;

  -- Une seule annonce par demande
  INSERT INTO public.demandes_ouvertes_notifiees (garde_id) VALUES (g.id)
  ON CONFLICT (garde_id) DO NOTHING;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT u.nom, u.ville INTO nom_proprio, ville FROM public.users u WHERE u.id = g.proprio_id;

  -- nuitee et pension désignent le même service (cf. lib/services.js)
  services_ok := CASE WHEN g.service IN ('nuitee', 'pension') THEN ARRAY['nuitee', 'pension']
                      WHEN g.service IS NOT NULL THEN ARRAY[g.service] END;
  libelle := CASE g.service
    WHEN 'garde_domicile' THEN 'une garde à domicile'
    WHEN 'garde_jour'     THEN 'une garde de jour'
    WHEN 'promenade'      THEN 'des promenades'
    WHEN 'visite'         THEN 'des visites'
    WHEN 'nuitee'         THEN 'une pension'
    WHEN 'pension'        THEN 'une pension'
    ELSE 'une garde' END;
  nb_jours := g.date_fin - g.date_debut + 1;
  periode  := public.periode_garde(g.date_debut, g.date_fin);

  FOR pawsitter IN
    SELECT u.id
    FROM public.users u
    WHERE u.role = 'petsitter'
      AND u.id <> g.proprio_id
      AND u.push_token LIKE 'ExponentPushToken%'
      AND (services_ok IS NULL OR u.services && services_ok)
      AND (SELECT count(*) FROM public.disponibilites d
           WHERE d.gardien_id = u.id AND d.date BETWEEN g.date_debut AND g.date_fin) = nb_jours
    LIMIT 200
  LOOP
    PERFORM public.envoyer_push(pawsitter, '🐾 Nouvelle demande pour toi',
      coalesce(nom_proprio, 'Un propriétaire')
        || CASE WHEN coalesce(ville, '') <> '' THEN ' (' || ville || ')' ELSE '' END
        || ' cherche ' || libelle || ' du ' || periode
        || CASE WHEN nb_animaux > 1 THEN ' pour ' || nb_animaux || ' animaux' ELSE '' END
        || '. Tu es disponible sur ces dates.',
      jsonb_build_object('type', 'demande_ouverte', 'garde_id', g.id));
    nb := nb + 1;
  END LOOP;

  UPDATE public.demandes_ouvertes_notifiees SET nb_pawsitters = nb WHERE garde_id = g.id;
EXCEPTION WHEN OTHERS THEN
  -- Une annonce ratée ne doit jamais empêcher la publication de la demande
  RAISE WARNING 'annoncer_demande_ouverte(%): %', p_garde_id, SQLERRM;
END;
$$;
REVOKE ALL ON FUNCTION public.annoncer_demande_ouverte(uuid) FROM PUBLIC, anon, authenticated;

-- ── Animaux liés à une demande (création ou modification) ──
CREATE OR REPLACE FUNCTION public.trg_annoncer_demande_animaux()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  gid uuid;
BEGIN
  FOR gid IN SELECT DISTINCT garde_id FROM nouvelles LOOP
    PERFORM public.annoncer_demande_ouverte(gid);
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_annoncer_demande_animaux ON public.gardes_animaux;
CREATE TRIGGER trg_annoncer_demande_animaux
  AFTER INSERT ON public.gardes_animaux
  REFERENCING NEW TABLE AS nouvelles
  FOR EACH STATEMENT EXECUTE FUNCTION public.trg_annoncer_demande_animaux();

-- ── Fiche animal terminée après la publication de la demande ──
CREATE OR REPLACE FUNCTION public.trg_annoncer_demande_fiche()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  gid uuid;
BEGIN
  IF NEW.fiche_complete AND NOT coalesce(OLD.fiche_complete, false) THEN
    FOR gid IN
      SELECT ga.garde_id FROM public.gardes_animaux ga
      JOIN public.gardes g ON g.id = ga.garde_id
      WHERE ga.animal_id = NEW.id AND g.statut = 'ouverte'
    LOOP
      PERFORM public.annoncer_demande_ouverte(gid);
    END LOOP;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_annoncer_demande_fiche ON public.animaux;
CREATE TRIGGER trg_annoncer_demande_fiche
  AFTER UPDATE OF fiche_complete ON public.animaux
  FOR EACH ROW EXECUTE FUNCTION public.trg_annoncer_demande_fiche();

REVOKE ALL ON FUNCTION public.trg_annoncer_demande_animaux() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.trg_annoncer_demande_fiche()   FROM PUBLIC, anon, authenticated;
