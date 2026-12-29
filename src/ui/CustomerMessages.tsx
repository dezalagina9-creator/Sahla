import { useCallback, useEffect, useState } from 'react';
import { db } from './cloud';
import type { Ctx } from './session';

type Conversation = { id: string; branch_id: string | null; branch_name?: string | null; channel: string; customer_name: string; customer_phone: string; customer_email: string | null; subject: string | null; status: 'open' | 'closed'; last_message_preview: string | null; last_message_at: string; unread_count: number };
type Message = { id: string; sender_type: 'customer' | 'business'; body: string; created_at: string; read_at: string | null };
const channelName: Record<string, string> = { store: 'المتجر', restaurant: 'المطعم', service: 'الخدمات', general: 'عام' };

export default function CustomerMessages({ ctx }: { ctx: Ctx }) {
  const [filter, setFilter] = useState<'open' | 'closed' | 'all'>('open');
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [selectedId, setSelectedId] = useState('');
  const [thread, setThread] = useState<{ conversation: any; messages: Message[] } | null>(null);
  const [draft, setDraft] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');
  const canManage = ['cfo', 'branch_manager'].includes(ctx.profile.role as string);

  const loadList = useCallback(async () => {
    const { data, error } = await db().rpc('customer_list_conversations', { p_status: filter });
    if (error) { setMsg(error.message); return; }
    const list = (data || []) as Conversation[];
    setConversations(list);
    if (selectedId && !list.some(c => c.id === selectedId) && filter !== 'all') {
      setSelectedId('');
      setThread(null);
    }
  }, [filter, selectedId]);

  const loadThread = useCallback(async (id: string) => {
    const { data, error } = await db().rpc('customer_get_business_conversation', { p_conversation_id: id });
    if (error) { setMsg(error.message); return; }
    setThread(data as any);
    await db().rpc('customer_mark_conversation_read', { p_conversation_id: id });
  }, []);

  useEffect(() => {
    void loadList();
    const timer = window.setInterval(() => { void loadList(); }, 8000);
    return () => window.clearInterval(timer);
  }, [loadList]);

  useEffect(() => {
    if (selectedId) void loadThread(selectedId);
    else setThread(null);
  }, [selectedId, loadThread]);
  useEffect(() => {
    if (!selectedId) return;
    const timer = window.setInterval(() => { void loadThread(selectedId); }, 8000);
    return () => window.clearInterval(timer);
  }, [selectedId, loadThread]);

  const sendReply = async () => {
    if (!selectedId || !draft.trim()) return;
    setBusy(true); setMsg('');
    const { error } = await db().rpc('customer_reply', { p_conversation_id: selectedId, p_message: draft.trim() });
    setBusy(false);
    if (error) { setMsg(error.message); return; }
    setDraft('');
    await Promise.all([loadThread(selectedId), loadList()]);
  };
  const closeConversation = async () => {
    if (!selectedId || !window.confirm('إغلاق المحادثة؟ يستطيع العميل إرسال رسالة جديدة لإعادة فتحها.')) return;
    setBusy(true); setMsg('');
    const { error } = await db().rpc('customer_close_conversation', { p_conversation_id: selectedId });
    setBusy(false);
    if (error) { setMsg(error.message); return; }
    await Promise.all([loadThread(selectedId), loadList()]);
  };

  if (!canManage) return <div className="card">ليس لديك صلاحية إدارة مراسلات العملاء.</div>;
  return <div className="pos">
    <div className="row"><h3>مراسلات العملاء</h3><span style={{ flex: 1 }} /><button type="button" onClick={() => void loadList()}>تحديث</button></div>
    <p>محادثات مباشرة داخل سهلة بين العميل والنشاط. كل رسالة محفوظة ويمكن متابعة المحادثة والرد عليها من هنا.</p>
    {msg && <div className="msg" onClick={() => setMsg('')}>{msg}</div>}
    <div className="row" style={{ alignItems: 'stretch', gap: 12, flexWrap: 'wrap' }}>
      <section className="card" style={{ flex: '1 1 300px', minWidth: 260, maxWidth: 430 }}>
        <div className="row"><h4>صندوق الوارد</h4><span style={{ flex: 1 }} /><select aria-label="فلترة المحادثات" value={filter} onChange={e => setFilter(e.target.value as any)}><option value="open">مفتوحة</option><option value="closed">مغلقة</option><option value="all">الكل</option></select></div>
        {conversations.length === 0 ? <small>لا توجد محادثات في هذا التصنيف.</small> : conversations.map(c => <button type="button" key={c.id} onClick={() => setSelectedId(c.id)} style={{ display: 'block', width: '100%', textAlign: 'start', margin: '6px 0', padding: 12, border: selectedId === c.id ? '2px solid var(--accent,#555)' : '1px solid var(--line,#ddd)', borderRadius: 10, background: selectedId === c.id ? 'var(--soft,#f4f4f4)' : 'var(--card,#fff)', color: 'inherit', cursor: 'pointer' }}>
          <div className="row"><b>{c.customer_name}</b><span style={{ flex: 1 }} />{c.unread_count > 0 && <span className="chip">{c.unread_count} جديدة</span>}</div>
          <small dir="ltr">{c.customer_phone}</small>
          <div>{c.subject || channelName[c.channel] || 'محادثة جديدة'}</div>
          <small>{c.branch_name || 'عام'} · {new Date(c.last_message_at).toLocaleString('ar-EG')}</small>
          <p style={{ margin: '6px 0 0', opacity: .75 }}>{c.last_message_preview || '—'}</p>
        </button>)}
      </section>
      <section className="card" style={{ flex: '2 1 420px', minWidth: 280 }}>
        {!thread ? <div style={{ padding: 32, textAlign: 'center' }}><h4>اختر محادثة</h4><small>ستظهر الرسائل هنا عند اختيار عميل من صندوق الوارد.</small></div> : <>
          <div className="row"><div><h4>{thread.conversation?.customer_name}</h4><a href={'tel:' + thread.conversation?.customer_phone} dir="ltr">{thread.conversation?.customer_phone}</a><div><small>{thread.conversation?.subject || channelName[thread.conversation?.channel] || 'محادثة'} · {thread.conversation?.status === 'open' ? 'مفتوحة' : 'مغلقة'}</small></div></div><span style={{ flex: 1 }} />{thread.conversation?.status === 'open' && <button type="button" disabled={busy} onClick={() => void closeConversation()}>إغلاق المحادثة</button>}</div>
          <div style={{ maxHeight: '55vh', minHeight: 260, overflowY: 'auto', display: 'flex', flexDirection: 'column', gap: 10, padding: 12, background: 'var(--soft,#f7f7f7)', borderRadius: 10, margin: '12px 0' }}>
            {(thread.messages || []).map(m => <div key={m.id} style={{ display: 'flex', justifyContent: m.sender_type === 'business' ? 'flex-end' : 'flex-start' }}>
              <div style={{ maxWidth: '85%', padding: 10, borderRadius: 12, background: m.sender_type === 'business' ? 'var(--accent,#333)' : 'var(--card,#fff)', color: m.sender_type === 'business' ? '#fff' : 'inherit', border: '1px solid var(--line,#ddd)' }}>
                <small>{m.sender_type === 'business' ? 'النشاط' : 'العميل'}</small>
                <p style={{ whiteSpace: 'pre-wrap', margin: '6px 0' }}>{m.body}</p>
                <small>{new Date(m.created_at).toLocaleString('ar-EG')}</small>
              </div>
            </div>)}
          </div>
          <textarea rows={3} maxLength={4000} placeholder="اكتب ردك للعميل…" value={draft} onChange={e => setDraft(e.target.value)} />
          <div className="row"><small>{draft.length}/4000</small><span style={{ flex: 1 }} /><button type="button" className="pay" disabled={busy || !draft.trim()} onClick={() => void sendReply()}>{busy ? 'جاري الإرسال…' : 'إرسال الرد'}</button></div>
        </>}
      </section>
    </div>
  </div>;
}
