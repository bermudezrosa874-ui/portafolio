-- Permite que los colaboradores agreguen referencias bibliográficas publicadas.
-- La edición, eliminación y gestión de borradores siguen reservadas a la administradora.
create policy "colaboradores agregan referencias publicadas"
  on public.bibliography_refs
  for insert
  to authenticated
  with check (
    (select private.is_collaborator())
    and published = true
  );
