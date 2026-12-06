CREATE OR REPLACE FUNCTION public.post_document_loyalty() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$ DECLARE mobile_number text; member_id uuid; original public.commerce_documents; earned bigint; net_points bigint; existing_points bigint; returned numeric; earning_rate integer;
 redeem bigint:=0; labelled numeric; bad_format integer; over_line integer; spent bigint; restored_total bigint; restore_now bigint; BEGIN
 IF NEW.status<>'confirmed' OR NEW.kind NOT IN ('sale','sale_return') THEN RETURN NEW; END IF;
 IF (NEW.kind='sale' AND NEW.actor_id IS DISTINCT FROM auth.uid()) OR (NEW.kind='sale' AND NOT public.has_business_role(NEW.business_id,'staff')) OR (NEW.kind='sale_return' AND NOT (public.has_business_role(NEW.business_id,'admin') OR public.has_business_role(NEW.business_id,'branch_manager'))) OR NOT public.can_access_branch(NEW.business_id,NEW.branch_id) THEN RAISE EXCEPTION 'Loyalty posting access denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.business_id::text,0));
 IF NEW.kind='sale' THEN
 mobile_number:=public.normalize_member_mobile(NEW.request->>'mobile'); IF mobile_number IS NULL THEN IF coalesce(NEW.request->>'redeemPoints','0')<>'0' THEN RAISE EXCEPTION 'A valid customer mobile number is required to redeem loyalty points'; END IF; RETURN NEW; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.business_settings WHERE business_id=NEW.business_id AND currency='NPR') THEN RAISE EXCEPTION 'Loyalty earning currently requires NPR'; END IF;
 INSERT INTO public.customer_memberships(business_id,mobile) VALUES(NEW.business_id,mobile_number) ON CONFLICT(business_id,mobile) DO NOTHING;
 SELECT id INTO member_id FROM public.customer_memberships WHERE business_id=NEW.business_id AND mobile=mobile_number;
 -- Redemption is checked and recorded BEFORE this sale's own points are earned, so a sale can never fund its own discount.
 IF coalesce(NEW.request->>'redeemPoints','0') !~ '^[0-9]{1,9}$' THEN RAISE EXCEPTION 'Invalid loyalty redemption'; END IF;
 redeem:=coalesce(NEW.request->>'redeemPoints','0')::bigint;
 IF jsonb_typeof(NEW.request->'lines')<>'array' OR jsonb_array_length(NEW.request->'lines')<>jsonb_array_length(NEW.lines) THEN RAISE EXCEPTION 'Invalid loyalty redemption'; END IF;
 SELECT count(*) FILTER (WHERE coalesce(rl->>'loyaltyDiscount','0') !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$') INTO bad_format FROM jsonb_array_elements(NEW.request->'lines') rl;
 IF bad_format>0 THEN RAISE EXCEPTION 'Invalid loyalty redemption'; END IF;
 SELECT coalesce(sum(coalesce(rl->>'loyaltyDiscount','0')::numeric),0), count(*) FILTER (WHERE coalesce(rl->>'loyaltyDiscount','0')::numeric>(dl->>'discount')::numeric)
  INTO labelled, over_line
  FROM jsonb_array_elements(NEW.request->'lines') WITH ORDINALITY a(rl,n) JOIN jsonb_array_elements(NEW.lines) WITH ORDINALITY b(dl,n) ON a.n=b.n;
 IF labelled*100<>redeem THEN RAISE EXCEPTION 'Loyalty discount must equal the redeemed points'; END IF;
 IF redeem>0 THEN
  IF over_line>0 THEN RAISE EXCEPTION 'Loyalty discount exceeds the line discount'; END IF;
  IF NEW.total<=0 THEN RAISE EXCEPTION 'Loyalty points cannot cover the whole sale'; END IF;
  IF public.loyalty_balance(NEW.business_id,member_id)<redeem THEN RAISE EXCEPTION 'Loyalty points balance is lower than the points requested'; END IF;
  INSERT INTO public.loyalty_redemptions(business_id,branch_id,membership_id,sale_id,document_id,kind,points,discount,actor_id) VALUES(NEW.business_id,NEW.branch_id,member_id,NEW.id,NEW.id,'spend',-redeem,redeem/100.0,NEW.actor_id);
 END IF;
 earned:=public.loyalty_earned_points(NEW.total,10);
 INSERT INTO public.loyalty_point_events(business_id,branch_id,membership_id,document_id,sale_id,points,actor_id,points_per_100) VALUES(NEW.business_id,NEW.branch_id,member_id,NEW.id,NEW.id,earned,NEW.actor_id,10);
 ELSE
 SELECT * INTO original FROM public.commerce_documents WHERE business_id=NEW.business_id AND id=NEW.source_id AND kind='sale' AND status='confirmed';
 SELECT membership_id,points,points_per_100 INTO member_id,earned,earning_rate FROM public.loyalty_point_events WHERE business_id=NEW.business_id AND document_id=NEW.source_id AND sale_id=NEW.source_id;
 IF member_id IS NULL THEN RETURN NEW; END IF;
 SELECT coalesce(sum(total),0) INTO returned FROM public.commerce_documents WHERE business_id=NEW.business_id AND source_id=NEW.source_id AND kind='sale_return' AND status='confirmed';
 SELECT coalesce(sum(points),0) INTO existing_points FROM public.loyalty_point_events WHERE business_id=NEW.business_id AND sale_id=NEW.source_id;
 net_points:=least(earned,greatest(0,public.loyalty_earned_points(original.total-returned,earning_rate)));
 INSERT INTO public.loyalty_point_events(business_id,branch_id,membership_id,document_id,sale_id,points,actor_id,points_per_100) VALUES(NEW.business_id,NEW.branch_id,member_id,NEW.id,NEW.source_id,net_points-existing_points,NEW.actor_id,earning_rate);
 -- Points spent on the original sale come back in proportion to the value returned (all of them on a full return). Earned points reverse as before.
 SELECT coalesce(-sum(points),0) INTO spent FROM public.loyalty_redemptions WHERE business_id=NEW.business_id AND sale_id=NEW.source_id AND kind='spend';
 IF spent>0 THEN
  SELECT coalesce(sum(points),0) INTO restored_total FROM public.loyalty_redemptions WHERE business_id=NEW.business_id AND sale_id=NEW.source_id AND kind='restore';
  IF original.total-returned<=0 THEN restore_now:=spent-restored_total;
  ELSE restore_now:=least(spent,floor(spent::numeric*returned/original.total)::bigint)-restored_total; END IF;
  IF restore_now>0 THEN INSERT INTO public.loyalty_redemptions(business_id,branch_id,membership_id,sale_id,document_id,kind,points,discount,actor_id) VALUES(NEW.business_id,NEW.branch_id,member_id,NEW.source_id,NEW.id,'restore',restore_now,restore_now/100.0,NEW.actor_id); END IF;
 END IF;
 END IF; RETURN NEW; END $$;
REVOKE ALL ON FUNCTION public.post_document_loyalty() FROM PUBLIC,anon,authenticated;
