DO $migration$
DECLARE
  v_definition text;
BEGIN
  v_definition := pg_get_functiondef(
    'public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid)'::regprocedure
  );
  IF position('from public.warehouse_stock' IN lower(v_definition)) = 0 THEN
    RAISE EXCEPTION 'expected_warehouse_stock_valuation_query_not_found';
  END IF;
  v_definition := replace(
    v_definition,
    'from public.warehouse_stock',
    'from public.stock_movements'
  );
  EXECUTE v_definition;
END
$migration$;

REVOKE ALL ON FUNCTION public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mfg_complete_order(uuid,jsonb,numeric,bigint,bigint,uuid) TO authenticated;
