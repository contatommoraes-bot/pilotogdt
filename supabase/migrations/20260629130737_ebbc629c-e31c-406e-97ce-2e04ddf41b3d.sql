
DROP POLICY IF EXISTS technicians_select_scope ON public.technicians;

CREATE POLICY technicians_select_scope
ON public.technicians
FOR SELECT
TO authenticated
USING (
  public.is_management(auth.uid())
  OR public.can_see_technician(auth.uid(), id)
);
