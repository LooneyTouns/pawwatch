-- Le pawsitter est prévenu quand le propriétaire valide (marque comme lu) son journal du jour.
CREATE OR REPLACE FUNCTION public.notifier_journal_valide()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path = public
AS $$
DECLARE
  nom_proprio text;
BEGIN
  IF NOT (coalesce(NEW.vu_par_proprio, false) AND NOT coalesce(OLD.vu_par_proprio, false)) THEN
    RETURN NEW;
  END IF;

  SELECT u.nom INTO nom_proprio
  FROM public.gardes g JOIN public.users u ON u.id = g.proprio_id
  WHERE g.id = NEW.garde_id;

  PERFORM public.envoyer_push(NEW.gardien_id, '👍 Journal validé',
    coalesce(nom_proprio, 'Le propriétaire') || ' a lu et validé ton journal du jour.',
    jsonb_build_object('type', 'journal_valide', 'garde_id', NEW.garde_id));
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notifier_journal_valide ON public.journaux;
CREATE TRIGGER trg_notifier_journal_valide
  AFTER UPDATE OF vu_par_proprio ON public.journaux
  FOR EACH ROW EXECUTE FUNCTION public.notifier_journal_valide();

REVOKE ALL ON FUNCTION public.notifier_journal_valide() FROM PUBLIC, anon, authenticated;
