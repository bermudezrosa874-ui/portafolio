-- Deleting an account or team member permanently removes their authored data.
-- Shared evidence is retained, but its member attribution is removed.

alter table public.bibliography_refs
  add column if not exists created_by uuid references auth.users (id) on delete cascade;
create index if not exists bibliography_refs_created_by_idx on public.bibliography_refs (created_by);

create or replace function private.set_bibliography_ref_creator()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := (select auth.uid());
  else
    new.created_by := old.created_by;
  end if;
  return new;
end;
$$;
revoke all on function private.set_bibliography_ref_creator() from public, anon, authenticated;

create trigger bibliography_ref_creator
  before insert or update on public.bibliography_refs
  for each row execute function private.set_bibliography_ref_creator();

create or replace function public.admin_list_member_storage(p_user_id uuid, p_member_id uuid)
returns table(bucket_id text, object_name text)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not private.is_admin() then
    raise exception 'Solo la administradora puede consultar los archivos a eliminar.' using errcode = '42501';
  end if;

  return query
  select distinct assets.bucket_id, assets.object_name
    from (
      select o.bucket_id, o.name as object_name
        from storage.objects o
       where p_user_id is not null and o.owner_id = p_user_id::text
      union all
      select 'members', m.photo_path from public.members m
       where m.photo_path is not null and (m.id = p_member_id or m.user_id = p_user_id)
      union all
      select 'contributions', c.file_path from public.contributions c
       where p_user_id is not null and c.uploaded_by = p_user_id and c.file_path is not null
      union all
      select 'covers', r.cover_path from public.resources r
       where p_user_id is not null and r.uploaded_by = p_user_id and r.cover_path is not null
      union all
      select 'deliverables', d.file_path from public.phase_deliverables d
       where p_user_id is not null and d.uploaded_by = p_user_id
      union all
      select 'evidences', e.image_path from public.evidences e
       where p_user_id is not null and e.created_by = p_user_id
      union all
      select 'evidences', e.thumb_path from public.evidences e
       where p_user_id is not null and e.created_by = p_user_id and e.thumb_path is not null
    ) assets
   where assets.bucket_id in ('members', 'contributions', 'covers', 'deliverables', 'evidences');
end;
$$;
revoke all on function public.admin_list_member_storage(uuid, uuid) from public, anon;
grant execute on function public.admin_list_member_storage(uuid, uuid) to authenticated;

create or replace function private.purge_member_data(p_user_id uuid, p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_user_id is not null then
    delete from public.notifications where actor_id = p_user_id;
    delete from public.activity_log where user_id = p_user_id;
    delete from public.phase_activities where created_by = p_user_id;
    delete from public.phase_deliverables where uploaded_by = p_user_id;
    delete from public.resources where uploaded_by = p_user_id;
    delete from public.videos where uploaded_by = p_user_id;
    delete from public.evidences where created_by = p_user_id;
    delete from public.contributions where uploaded_by = p_user_id;
    delete from public.bibliography_refs where created_by = p_user_id;
  end if;

  if p_member_id is not null then
    update public.evidences
       set member_ids = array_remove(member_ids, p_member_id)
     where member_ids @> array[p_member_id];
    delete from public.members where id = p_member_id;
  end if;

  if p_user_id is not null then
    delete from public.member_emails
     where email = (select lower(email) from auth.users where id = p_user_id);
    delete from auth.users where id = p_user_id;
  end if;
end;
$$;
revoke all on function private.purge_member_data(uuid, uuid) from public, anon, authenticated;

create or replace function public.admin_delete_account(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member_id uuid;
begin
  if not private.is_admin() then
    raise exception 'Solo la administradora puede eliminar cuentas.' using errcode = '42501';
  end if;
  if p_user_id = (select auth.uid()) then
    raise exception 'No puedes eliminar tu propia cuenta.' using errcode = '42501';
  end if;
  if exists (select 1 from public.profiles where user_id = p_user_id and role = 'admin') then
    raise exception 'No se puede eliminar a la administradora del portafolio.' using errcode = '42501';
  end if;
  if not exists (select 1 from auth.users where id = p_user_id) then
    raise exception 'La cuenta no existe.';
  end if;

  select id into v_member_id from public.members where user_id = p_user_id;
  perform private.purge_member_data(p_user_id, v_member_id);
end;
$$;
revoke all on function public.admin_delete_account(uuid) from public, anon;
grant execute on function public.admin_delete_account(uuid) to authenticated;

create or replace function public.admin_delete_member(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid;
begin
  if not private.is_admin() then
    raise exception 'Solo la administradora puede eliminar fichas.' using errcode = '42501';
  end if;

  select user_id into v_user_id from public.members where id = p_member_id;
  if not found then
    raise exception 'La ficha no existe.';
  end if;
  if v_user_id = (select auth.uid())
     or exists (select 1 from public.profiles where user_id = v_user_id and role = 'admin') then
    raise exception 'No se puede eliminar la ficha de la administradora.' using errcode = '42501';
  end if;

  perform private.purge_member_data(v_user_id, p_member_id);
end;
$$;
revoke all on function public.admin_delete_member(uuid) from public, anon;
grant execute on function public.admin_delete_member(uuid) to authenticated;
