
DROP POLICY IF EXISTS operational_visits_insert_pipeline ON public.operational_visits;

CREATE POLICY operational_visits_insert_pipeline
ON public.operational_visits
FOR INSERT
TO authenticated
WITH CHECK (
  public.can_perform_action('import', auth.uid())
  OR public.can_perform_action('consolidate', auth.uid())
  OR (
    public.can_perform_action('add_manual_stop', auth.uid())
    AND (
      technician_id IS NULL
      OR public.can_see_technician(auth.uid(), technician_id)
    )
  )
);
