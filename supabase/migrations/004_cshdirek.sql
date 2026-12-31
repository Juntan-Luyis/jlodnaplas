-- CSHDirek : paiement avec vérification manuelle. Écrivez votre numéro marchand entre les apostrophes, puis exécutez.
do $$
declare v_num text := '';
begin
  if v_num = '' then raise exception 'Ajoutez votre numéro CSHDirek dans v_num avant d''exécuter ce script.'; end if;
  update public.settings set value =
    (select coalesce(jsonb_object_agg(k, v || '{"enabled": false}'::jsonb), '{}'::jsonb) from jsonb_each(value) as e(k, v))
    || jsonb_build_object('cshdirek', jsonb_build_object('enabled', true, 'label', 'CSHDirek',
       'instructions', 'Louvri aplikasyon CSHDirek, voye montan an sou nimewo ' || v_num || ', epi voye referans tranzaksyon an ba nou.'))
  where key = 'payment_methods';
end $$;
