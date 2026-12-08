-- 親の送信取り消し と、出られなかった でんわ の記録

-- ========== 送信取り消し (親のみ・自分のメッセージ・期限なし) ==========
-- メッセージの行を消す。写真のファイルは、アプリが先にストレージ API で消す (SQL からは消せないため)。
-- 消すと Realtime の DELETE で、開いている画面からも消える。
create function public.unsend_message(msg_id bigint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.i_am_parent() then raise exception '送信取り消しは おとなだけです'; end if;
  delete from public.messages where id = msg_id and sender_id = public.my_member_id();
  if not found then raise exception '取り消せるメッセージが見つかりません'; end if;
end $$;

revoke execute on function public.unsend_message(bigint) from public, anon;
grant execute on function public.unsend_message(bigint) to authenticated;

-- 親は自分が送った写真のファイルを消せる
create policy "親は自分の写真を削除" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'chat-images'
    and owner_id = (select auth.uid())::text
    and (select public.i_am_parent())
  );

-- 取り消したメッセージの通知は、相手の端末で「とりけされました」に置き換える (同じ tag の通知を上書き)
create function private.notify_unsend() returns trigger
language plpgsql security definer set search_path = '' as $$
declare subs jsonb;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
    into subs
    from public.push_subscriptions s
    join public.conversation_members cm on cm.member_id = s.member_id
    where cm.conversation_id = old.conversation_id and cm.member_id <> old.sender_id;
  if jsonb_array_length(subs) = 0 then return old; end if;

  perform net.http_post(
    url := (select value from private.settings where key = 'push_url'),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || (select value from private.settings where key = 'push_jwt'),
      'x-webhook-secret', (select value from private.settings where key = 'push_secret')
    ),
    body := jsonb_build_object(
      'title', 'さくらトーク',
      'body', 'メッセージは とりけされました',
      'tag', old.conversation_id,
      'replace', true,
      'subs', subs
    )
  );
  return old;
exception when others then
  return old;
end $$;

create trigger messages_unsend_push
  after delete on public.messages
  for each row execute function private.notify_unsend();

-- ========== 出られなかった でんわ ==========
-- 呼び出しが終わったら (出なかった・出られなかった・取り消した)、トークに記録を残す。
-- このメッセージにも通常のプッシュ通知が出るので、iOS 12 で通知が来ない端末でも、あとで気づける。
create function private.log_unanswered_call() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.status = 'ringing' and new.status in ('missed', 'declined', 'canceled') then
    insert into public.messages (conversation_id, sender_id, body)
    values (
      new.conversation_id, new.caller_id,
      (case when new.video then '📹' else '📞' end) || ' でんわ（' ||
      case new.status when 'declined' then 'でられませんでした' when 'canceled' then 'とりけしました' else 'でませんでした' end
      || '）'
    );
  end if;
  return new;
end $$;

create trigger calls_log_unanswered
  after update of status on public.calls
  for each row execute function private.log_unanswered_call();

-- 呼び出しの 60 秒打ち切りを、だれも操作しなくても毎分行う (以前は次の操作まで「呼び出し中」のままだった)
create extension if not exists pg_cron;
select cron.schedule('expire-ringing-calls', '* * * * *', 'select private.expire_ringing()');
