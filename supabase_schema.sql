begin;

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null default 'New conversation' check (char_length(btrim(title)) between 1 and 150),
  selected_provider text not null default 'ollama' check (selected_provider in ('ollama', 'gemini')),
  selected_model text not null default 'llama3.2' check (char_length(selected_model) between 1 and 150),
  mode text not null default 'chat' check (mode in ('chat', 'rag')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, user_id)
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  turn_id uuid not null,
  position bigint generated always as identity,
  role text not null check (role in ('user', 'assistant')),
  content text not null,
  provider text check (provider in ('ollama', 'gemini')),
  model text check (char_length(model) between 1 and 150),
  sources jsonb not null default '[]' check (jsonb_typeof(sources) = 'array'),
  status text not null default 'complete' check (status in ('generating', 'complete', 'interrupted', 'failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (conversation_id, turn_id, role),
  check ((role = 'user' and length(btrim(content)) between 1 and 6000 and provider is null and model is null
         and status = 'complete') or (role = 'assistant' and provider is not null and model is not null))
);

create table if not exists public.documents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid(),
  conversation_id uuid not null,
  filename text not null check (char_length(filename) between 1 and 255),
  file_type text not null check (file_type in ('pdf', 'txt')),
  file_size integer not null check (file_size between 1 and 20971520),
  storage_path text not null,
  file_hash text not null check (file_hash ~ '^[a-f0-9]{64}$'),
  status text not null check (status in ('queued', 'extracting_text', 'analyzing_tables', 'analyzing_visual',
                                        'embedding', 'indexing', 'ready', 'ready_partial', 'failed')),
  warnings jsonb not null default '[]' check (jsonb_typeof(warnings) = 'array'),
  error text,
  multimodal boolean not null default false,
  page_count integer not null check (page_count between 1 and 100),
  created_at timestamptz not null default now(),
  foreign key (conversation_id, user_id) references public.conversations(id, user_id) on delete cascade,
  unique (conversation_id, file_hash)
);

create table if not exists public.user_preferences (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  theme text not null default 'system' check (theme in ('light', 'dark', 'system')),
  default_provider text check (default_provider in ('ollama', 'gemini')),
  default_model text check (char_length(default_model) between 1 and 150),
  last_provider text check (last_provider in ('ollama', 'gemini')),
  last_model text check (char_length(last_model) between 1 and 150)
);

create index if not exists conversations_recent on public.conversations(user_id, updated_at desc);
create unique index if not exists messages_position on public.messages(conversation_id, position);
create index if not exists documents_owner_hash on public.documents(user_id, file_hash);

alter table public.conversations enable row level security;
alter table public.messages enable row level security;
alter table public.documents enable row level security;
alter table public.user_preferences enable row level security;

revoke all on public.conversations, public.messages, public.documents, public.user_preferences from anon;
grant select, insert, update, delete on public.conversations, public.messages, public.documents, public.user_preferences to authenticated;
grant usage, select on sequence public.messages_position_seq to authenticated;

drop policy if exists own_conversations on public.conversations;
create policy own_conversations on public.conversations for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists own_messages on public.messages;
create policy own_messages on public.messages for all to authenticated
  using (exists (select 1 from public.conversations c where c.id = conversation_id and c.user_id = (select auth.uid())))
  with check (exists (select 1 from public.conversations c where c.id = conversation_id and c.user_id = (select auth.uid())));
drop policy if exists own_documents on public.documents;
create policy own_documents on public.documents for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists own_preferences on public.user_preferences;
create policy own_preferences on public.user_preferences for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

create or replace function public.assistant_set_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := clock_timestamp();
  return new;
end;
$$;

create or replace function public.assistant_touch_conversation() returns trigger
language plpgsql set search_path = '' as $$
begin
  update public.conversations set updated_at = clock_timestamp()
    where id = coalesce(new.conversation_id, old.conversation_id);
  return null;
end;
$$;

drop trigger if exists assistant_conversation_updated on public.conversations;
create trigger assistant_conversation_updated before update on public.conversations
for each row execute function public.assistant_set_updated_at();
drop trigger if exists assistant_message_updated on public.messages;
create trigger assistant_message_updated before update on public.messages
for each row execute function public.assistant_set_updated_at();
drop trigger if exists assistant_message_activity on public.messages;
create trigger assistant_message_activity after insert or update on public.messages
for each row execute function public.assistant_touch_conversation();
drop trigger if exists assistant_document_activity on public.documents;
create trigger assistant_document_activity after insert or delete on public.documents
for each row execute function public.assistant_touch_conversation();

create or replace function public.assistant_start_turn(
  p_conversation uuid, p_turn uuid, p_content text, p_provider text,
  p_model text, p_mode text, p_regenerate boolean
) returns jsonb
language plpgsql security invoker set search_path = '' as $$
declare
  current_conversation public.conversations;
  question public.messages;
  reply public.messages;
begin
  select * into current_conversation from public.conversations c
    where c.id = p_conversation and c.user_id = auth.uid() for update;
  if not found then
    return jsonb_build_object('outcome', 'missing');
  end if;

  update public.messages set status = 'interrupted'
    where conversation_id = p_conversation and status = 'generating'
      and updated_at < clock_timestamp() - interval '10 minutes';
  if exists (select 1 from public.messages
             where conversation_id = p_conversation and status = 'generating') then
    return jsonb_build_object('outcome', 'busy');
  end if;

  select * into question from public.messages
    where conversation_id = p_conversation and turn_id = p_turn and role = 'user';
  if question.id is not null and question.content <> p_content then
    return jsonb_build_object('outcome', 'conflict');
  end if;
  select * into reply from public.messages
    where conversation_id = p_conversation and turn_id = p_turn and role = 'assistant';
  if reply.id is not null and not p_regenerate then
    return jsonb_build_object('outcome', 'replay', 'question', to_jsonb(question), 'reply', to_jsonb(reply));
  end if;
  if p_regenerate and question.id is null then
    return jsonb_build_object('outcome', 'conflict');
  end if;

  if question.id is null then
    if not exists (select 1 from public.messages where conversation_id = p_conversation and role = 'user')
      and current_conversation.title = 'New conversation' then
      update public.conversations set title =
        left(regexp_replace(btrim(p_content), '[[:space:]]+', ' ', 'g'), 65)
        where id = p_conversation;
    end if;
    insert into public.messages(conversation_id, turn_id, role, content)
    values (p_conversation, p_turn, 'user', p_content) returning * into question;
  end if;
  if reply.id is null then
    insert into public.messages(conversation_id, turn_id, role, content, provider, model, status)
    values (p_conversation, p_turn, 'assistant', '', p_provider, p_model, 'generating') returning * into reply;
  else
    update public.messages set content = '', sources = '[]', provider = p_provider, model = p_model,
      status = 'generating' where id = reply.id returning * into reply;
  end if;
  update public.conversations set selected_provider = p_provider, selected_model = p_model, mode = p_mode
    where id = p_conversation;
  return jsonb_build_object('outcome', 'started', 'question', to_jsonb(question), 'reply', to_jsonb(reply));
end;
$$;

revoke all on function public.assistant_start_turn(uuid, uuid, text, text, text, text, boolean) from public, anon;
grant execute on function public.assistant_start_turn(uuid, uuid, text, text, text, text, boolean) to authenticated;

commit;
