-- 0176: audit the dormant business-scoped WhatsApp reminder settings table.
-- Its settings.edit policy permits insert/update/delete, but no audit trigger existed.
CREATE OR REPLACE FUNCTION public.audit_whatsapp_credit_reminder_settings()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  old_row jsonb;
  new_row jsonb;
  business_id uuid;
  action_name text;
BEGIN
  IF TG_OP='DELETE' THEN
    old_row:=to_jsonb(OLD);
    business_id:=OLD.business_id;
    action_name:='settings.whatsapp_credit_reminder.delete';
    PERFORM public.write_audit(business_id,action_name,TG_TABLE_NAME,business_id::text,old_row,NULL);
    RETURN OLD;
  ELSIF TG_OP='INSERT' THEN
    new_row:=to_jsonb(NEW);
    business_id:=NEW.business_id;
    action_name:='settings.whatsapp_credit_reminder.create';
    PERFORM public.write_audit(business_id,action_name,TG_TABLE_NAME,business_id::text,NULL,new_row);
    RETURN NEW;
  ELSE
    old_row:=to_jsonb(OLD);
    new_row:=to_jsonb(NEW);
    business_id:=NEW.business_id;
    action_name:='settings.whatsapp_credit_reminder.update';
    PERFORM public.write_audit(business_id,action_name,TG_TABLE_NAME,business_id::text,old_row,new_row);
    RETURN NEW;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.audit_whatsapp_credit_reminder_settings() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS whatsapp_credit_reminder_settings_audit ON public.whatsapp_credit_reminder_settings;
CREATE TRIGGER whatsapp_credit_reminder_settings_audit
AFTER INSERT OR UPDATE OR DELETE ON public.whatsapp_credit_reminder_settings
FOR EACH ROW EXECUTE FUNCTION public.audit_whatsapp_credit_reminder_settings();
