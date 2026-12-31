-- JLODNA Plas — Expiration d'une session Stripe Checkout = annulation immédiate de la commande et libération du stock. Exécuter APRÈS 30_payments.sql. Idempotent.
alter table public.payments add column if not exists checkout_session text;

-- Mémorise la session Checkout la plus récente de la commande (service_role uniquement).
create or replace function public.set_checkout_session(p_order_id uuid, p_method text, p_session text) returns void
language sql security definer set search_path = public as $$
  update public.payments set checkout_session = left(p_session, 200), updated_at = now() where order_id = p_order_id and method = p_method
$$;
revoke all on function public.set_checkout_session(uuid, text, text) from public, anon, authenticated;
grant execute on function public.set_checkout_session(uuid, text, text) to service_role;

-- Annule UNE commande non payée (libère le stock réservé). Ne fait rien si :
--  · la session qui expire n'est plus la plus récente (le client a relancé le paiement) → 'superseded'
--  · la commande est déjà payée / annulée / en cours de traitement → 'not_cancellable'
create or replace function public.cancel_unpaid_order(p_order_id uuid, p_method text, p_session text default null) returns text
language plpgsql security definer set search_path = public as $$
declare o public.orders; it record; v_var public.product_variants; v_sess text;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found then return 'not_found'; end if;
  if o.payment_method is distinct from p_method or o.status <> 'new' or o.payment_status not in ('pending','failed') then return 'not_cancellable'; end if;
  if p_session is not null then
    select checkout_session into v_sess from public.payments where order_id = o.id and method = p_method;
    if v_sess is distinct from p_session then return 'superseded'; end if;
  end if;
  for it in select variant_id, product_id, quantity from public.order_items where order_id = o.id and variant_id is not null order by variant_id loop
    select * into v_var from public.product_variants where id = it.variant_id for update;
    if not found then continue; end if;
    update public.product_variants set reserved_quantity = greatest(reserved_quantity - it.quantity, 0) where id = it.variant_id;
    insert into public.inventory_movements(product_id, variant_id, type, stock_delta, reserved_delta, stock_after, reserved_after, reason, order_id, created_by)
    values (it.product_id, it.variant_id, 'release', 0, -it.quantity, v_var.stock_quantity, greatest(v_var.reserved_quantity - it.quantity, 0), 'Session de paiement expirée ' || o.order_number, o.id, null);
  end loop;
  update public.orders set status = 'cancelled', payment_status = 'failed' where id = o.id;
  insert into public.notifications(user_id, audience, type, title, body, link)
  values (o.user_id, 'customer', 'order_cancelled', 'Commande ' || o.order_number || ' annulée : paiement non reçu', 'La page de paiement a expiré. Vous pouvez repasser commande à tout moment.', '/orders');
  insert into public.audit_logs(user_id, user_email, action, entity, entity_id, details)
  values (null, 'système', 'order_auto_cancelled', 'orders', o.id::text, jsonb_build_object('order_number', o.order_number, 'reason', 'checkout_session_expired'));
  return 'cancelled';
end $$;
revoke all on function public.cancel_unpaid_order(uuid, text, text) from public, anon, authenticated;
grant execute on function public.cancel_unpaid_order(uuid, text, text) to service_role;
