import { useQueryClient } from '@tanstack/react-query';
import {
  AlertTriangle,
  BarChart3,
  Bot,
  Boxes,
  Check,
  CheckCheck,
  CheckCircle2,
  ClipboardCheck,
  Download,
  FileSpreadsheet,
  Loader2,
  Megaphone,
  Mic,
  PackagePlus,
  PhoneCall,
  Scale,
  ShieldCheck,
  Sparkles,
  Square,
  Users,
  Volume2,
  Wallet,
  X,
  Zap,
} from 'lucide-react';
import { useEffect, useRef, useState, type FormEvent } from 'react';
import {
  ApiError,
  type WorkflowKind,
  type WorkflowRunResultDto,
} from '../api/types';
import { useApp } from '../context/AppContext';
import { formatPaiseInr } from '../domain/money';
import {
  canRecordMicrophone,
  getBrowserSpeechRecognitionCtor,
  listenWithBrowserSpeech,
  speakText,
  startWavRecording,
  stopSpeaking,
  type WavRecordingSession,
} from '../voice/voiceAi';

type AgentCategory = 'all' | 'daily' | 'orders' | 'money';

interface AgentCardSpec {
  id: WorkflowKind;
  category: Exclude<AgentCategory, 'all'>;
  titleEn: string;
  titleTa: string;
  descEn: string;
  descTa: string;
  savesEn: string;
  toneBg: string;
  toneBorder: string;
  iconColor: string;
  needsInput?: boolean;
  placeholderEn?: string;
  placeholderTa?: string;
}

const AGENT_CARDS: AgentCardSpec[] = [
  {
    id: 'voice_batch_progress',
    category: 'daily',
    titleEn: 'Voice Batch Logger',
    titleTa: 'குரல் மொத்த பணி பதிவு',
    descEn: 'Speak 1 line to log 5–10 members’ daily work at once',
    descTa: '1 வரியில் பல உறுப்பினர்களின் பணியைப் பதிவு செய்',
    savesEn: 'Replaces 12 clicks',
    toneBg: '#EDF4FE',
    toneBorder: '#C7DCFA',
    iconColor: '#2458B8',
    needsInput: true,
    placeholderEn: 'e.g. "Meena finished 8 bags, Revathi 6, Jaya 4"',
    placeholderTa: 'உதா: "மீனா 8 பைகள், ரேவதி 6, ஜெயா 4"',
  },
  {
    id: 'deadline_rescue',
    category: 'daily',
    titleEn: 'Deadline Rescue',
    titleTa: 'காலக்கெடு மீட்பு',
    descEn: 'Auto-rebalance behind members & notify group',
    descTa: 'பின்தங்கிய பணியைப் பகிர்ந்து குழுவுக்கு அறிவிக்கும்',
    savesEn: 'Replaces 8 clicks',
    toneBg: '#FFF4ED',
    toneBorder: '#FCD9C5',
    iconColor: '#D95338',
  },
  {
    id: 'daily_checkin',
    category: 'daily',
    titleEn: 'Morning Brief & Nudge',
    titleTa: 'தினசரி சுருக்கம் & நினைவூட்டல்',
    descEn: 'Diagnose progress + draft bilingual check-in',
    descTa: 'இன்றைய நிலை + குழு நினைவூட்டல் தயாரிக்கும்',
    savesEn: 'Replaces 6 clicks',
    toneBg: '#EEF7F2',
    toneBorder: '#CBEBD9',
    iconColor: '#0F6E55',
  },
  {
    id: 'smart_order',
    category: 'orders',
    titleEn: '1-Line Smart Order',
    titleTa: 'குரல் / 1-வரி புதிய ஆர்டர்',
    descEn: 'Speak or type → Cost, create & split 15 ways',
    descTa: '1 வரியில் செலவு, ஆர்டர் & 15 பேர் பகிர்வு',
    savesEn: 'Replaces 12 clicks',
    toneBg: '#EEF4FF',
    toneBorder: '#C9DAFB',
    iconColor: '#1D4ED8',
    needsInput: true,
    placeholderEn: 'e.g. "300 Jute Bags for Madras Crafts in 15 days at 120 rupees, materials 9000"',
    placeholderTa: 'உதா: "300 சணல் பைகள் 15 நாட்களில் 120 ரூபாய் வீதம்"',
  },
  {
    id: 'order_closeout',
    category: 'orders',
    titleEn: 'Order Closeout',
    titleTa: 'ஆர்டர் நிறைவு',
    descEn: 'Mark complete, verify final ledger & notify group',
    descTa: 'ஆர்டரை நிறைவு செய்து இறுதி பேரேடு சரிபார்',
    savesEn: 'Replaces 8 clicks',
    toneBg: '#EAFBF1',
    toneBorder: '#BCEFD1',
    iconColor: '#15803D',
  },
  {
    id: 'inventory_restock',
    category: 'orders',
    titleEn: 'Inventory Restock',
    titleTa: 'சரக்கு நிரப்புதல்',
    descEn: 'Flag low BOM stock, compute reorder & supplier draft',
    descTa: 'குறைந்த மூலப்பொருள் கண்டறிந்து ஆர்டர் தயாரிக்கும்',
    savesEn: 'Replaces 7 clicks',
    toneBg: '#FFF7EB',
    toneBorder: '#FBE0B4',
    iconColor: '#B45309',
  },
  {
    id: 'buyer_quote_guard',
    category: 'orders',
    titleEn: 'Buyer Margin Guard',
    titleTa: 'விலை & லாப பாதுகாப்பு',
    descEn: 'Check THIN/LOSS margin & draft Sandbox counter-quote',
    descTa: 'லாபம் சரிபார்த்து வாங்குநர் விலைப்பதிவு (Sandbox)',
    savesEn: 'Replaces 6 clicks',
    toneBg: '#FDF2F8',
    toneBorder: '#FBCFE8',
    iconColor: '#BE185D',
  },
  {
    id: 'payout_prep',
    category: 'money',
    titleEn: 'Payout Audit & Verify',
    titleTa: 'ஊதிய தணிக்கை & சரிபார்ப்பு',
    descEn: 'Reconcile ledgers, verify hashes & alert group',
    descTa: 'பேரேடு சரிபார்த்து உறுப்பினர்களுக்கு அறிவிக்கும்',
    savesEn: 'Replaces 6 clicks',
    toneBg: '#FEF7E6',
    toneBorder: '#F7DF9F',
    iconColor: '#B4690E',
  },
  {
    id: 'quorum_chaser',
    category: 'money',
    titleEn: 'Quorum Chaser',
    titleTa: 'ஒப்புதல் நினைவூட்டல்',
    descEn: 'Audit Selvi + 50% member acks & nudge pending signers',
    descTa: 'நிலுவை ஊதிய ஒப்புதல்களைச் சரிபார்த்து நினைவூட்டும்',
    savesEn: 'Replaces 5 clicks',
    toneBg: '#F3F0FF',
    toneBorder: '#DDD6FE',
    iconColor: '#6D28D9',
  },
  {
    id: 'weekly_report',
    category: 'money',
    titleEn: 'Federation Report',
    titleTa: 'கூட்டமைப்பு அறிக்கை',
    descEn: '30-day revenue, earnings & LokOS Sandbox CSV export',
    descTa: '30 நாள் வருமானம் & LokOS Sandbox CSV அறிக்கை',
    savesEn: 'Replaces 10 clicks',
    toneBg: '#ECFEFF',
    toneBorder: '#A5F3FC',
    iconColor: '#0E7490',
  },
];

function agentIcon(id: WorkflowKind) {
  switch (id) {
    case 'voice_batch_progress':
      return <ClipboardCheck className="h-4 w-4" aria-hidden="true" />;
    case 'deadline_rescue':
      return <Zap className="h-4 w-4" aria-hidden="true" />;
    case 'daily_checkin':
      return <Megaphone className="h-4 w-4" aria-hidden="true" />;
    case 'smart_order':
      return <PackagePlus className="h-4 w-4" aria-hidden="true" />;
    case 'order_closeout':
      return <CheckCheck className="h-4 w-4" aria-hidden="true" />;
    case 'inventory_restock':
      return <Boxes className="h-4 w-4" aria-hidden="true" />;
    case 'buyer_quote_guard':
      return <Scale className="h-4 w-4" aria-hidden="true" />;
    case 'payout_prep':
      return <Wallet className="h-4 w-4" aria-hidden="true" />;
    case 'quorum_chaser':
      return <Users className="h-4 w-4" aria-hidden="true" />;
    case 'weekly_report':
      return <FileSpreadsheet className="h-4 w-4" aria-hidden="true" />;
  }
}

export function AgentAutopilotPanel({
  onStartVoiceCall,
}: {
  onStartVoiceCall?: () => void;
}) {
  const { api, locale, isOnline } = useApp();
  const queryClient = useQueryClient();
  const isTa = locale === 'ta';

  const [category, setCategory] = useState<AgentCategory>('all');
  const [runningKind, setRunningKind] = useState<WorkflowKind | null>(null);
  const [result, setResult] = useState<WorkflowRunResultDto | null>(null);
  const [decisionState, setDecisionState] = useState<'idle' | 'applying' | 'approved' | 'dismissed'>('idle');
  const [errorText, setErrorText] = useState<string | null>(null);
  const [inputWorkflow, setInputWorkflow] = useState<WorkflowKind | null>(null);
  const [instructionText, setInstructionText] = useState('');
  const [speaking, setSpeaking] = useState(false);

  const [micState, setMicState] = useState<'idle' | 'listening' | 'transcribing'>('idle');
  const wavSessionRef = useRef<WavRecordingSession | null>(null);
  const browserStopRef = useRef<(() => void) | null>(null);
  const micStateRef = useRef(micState);
  micStateRef.current = micState;

  const voiceSupported =
    canRecordMicrophone() || Boolean(getBrowserSpeechRecognitionCtor());

  useEffect(() => {
    return () => {
      wavSessionRef.current?.cancel();
      browserStopRef.current?.();
      stopSpeaking();
    };
  }, []);

  if (!api.runWorkflow) {
    return null;
  }

  const visibleCards =
    category === 'all' ? AGENT_CARDS : AGENT_CARDS.filter((c) => c.category === category);
  const activeInputSpec = AGENT_CARDS.find((c) => c.id === inputWorkflow);

  async function executeWorkflow(workflow: WorkflowKind, instruction?: string) {
    if (!api.runWorkflow || runningKind) return;
    stopSpeaking();
    setSpeaking(false);
    setRunningKind(workflow);
    setErrorText(null);
    setDecisionState('idle');

    try {
      const inventoryItems =
        workflow === 'inventory_restock' ? await api.getInventory() : undefined;
      const out = await api.runWorkflow({
        workflow,
        ...(instruction ? { instruction } : {}),
        ...(inventoryItems ? { inventoryItems } : {}),
      });
      setResult(out);
      void queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
    } catch (err) {
      if (err instanceof ApiError) {
        setErrorText(isTa ? err.messageTa : err.message);
      } else {
        setErrorText(err instanceof Error ? err.message : String(err));
      }
    } finally {
      setRunningKind(null);
    }
  }

  function handleCardClick(card: AgentCardSpec) {
    if (!isOnline || runningKind) return;
    if (card.needsInput) {
      setInputWorkflow(card.id);
      setInstructionText('');
      return;
    }
    setInputWorkflow(null);
    void executeWorkflow(card.id);
  }

  function handleInputSubmit(e: FormEvent) {
    e.preventDefault();
    if (!inputWorkflow) return;
    void executeWorkflow(inputWorkflow, instructionText.trim() || undefined);
  }

  async function stopInputMicAndRun() {
    const session = wavSessionRef.current;
    if (!session || !inputWorkflow) return;
    wavSessionRef.current = null;
    setMicState('transcribing');
    try {
      const wavBlob = await session.stop();
      if (api.speechStt) {
        const stt = await api.speechStt({ audioBlob: wavBlob, language: locale });
        const transcript = (stt.transcript || stt.command_text || '').trim();
        setMicState('idle');
        if (transcript) {
          setInstructionText(transcript);
          await executeWorkflow(inputWorkflow, transcript);
          return;
        }
      }
      setMicState('idle');
      setErrorText(isTa ? 'குரல் தெளிவாகக் கேட்கவில்லை.' : 'Could not catch that clearly. Please speak again or type.');
    } catch (err) {
      setMicState('idle');
      setErrorText(err instanceof Error ? err.message : 'Voice recognition failed.');
    }
  }

  async function handleInputMicToggle() {
    if (!isOnline || runningKind || !inputWorkflow) return;
    setErrorText(null);
    if (micState === 'listening') {
      if (wavSessionRef.current) {
        await stopInputMicAndRun();
      } else if (browserStopRef.current) {
        browserStopRef.current();
        browserStopRef.current = null;
        setMicState('idle');
      }
      return;
    }
    if (micState !== 'idle') return;

    if (api.speechStt && canRecordMicrophone()) {
      try {
        const session = await startWavRecording({
          autoStopOnSilence: true,
          silenceMs: 1600,
          onAutoStop: () => {
            if (micStateRef.current === 'listening') {
              void stopInputMicAndRun();
            }
          },
        });
        wavSessionRef.current = session;
        setMicState('listening');
        return;
      } catch {
        if (!getBrowserSpeechRecognitionCtor()) {
          setErrorText('Microphone permission is required.');
          return;
        }
      }
    }

    if (getBrowserSpeechRecognitionCtor()) {
      setMicState('listening');
      const handle = listenWithBrowserSpeech(locale);
      browserStopRef.current = handle.stop;
      try {
        const transcript = await handle.promise;
        browserStopRef.current = null;
        setMicState('idle');
        if (transcript.trim()) {
          setInstructionText(transcript.trim());
          await executeWorkflow(inputWorkflow, transcript.trim());
        }
      } catch (err) {
        browserStopRef.current = null;
        setMicState('idle');
        setErrorText(err instanceof Error ? err.message : 'Speech recognition failed.');
      }
    }
  }

  function handleSpeakSummary() {
    if (!result) return;
    if (speaking) {
      stopSpeaking();
      setSpeaking(false);
      return;
    }
    const text = isTa ? result.summary_ta : result.summary_en;
    void speakText({
      text,
      language: locale,
      api: isOnline ? api : undefined,
      onStart: () => setSpeaking(true),
      onEnd: () => setSpeaking(false),
    });
  }

  function handleDownloadCsv(csvText: string, filename: string) {
    const blob = new Blob([csvText], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
    URL.revokeObjectURL(url);
  }

  async function handleDecision(decision: 'approved' | 'dismissed') {
    if (!result?.proposal_id || decisionState === 'applying') return;
    setDecisionState('applying');
    setErrorText(null);
    try {
      await api.decideProposal(result.proposal_id, decision);
      if (decision === 'approved' && result.workflow === 'inventory_restock') {
        const restockItems = Array.isArray(result.preview.restock_items)
          ? (result.preview.restock_items as Array<{ id?: string; order_qty?: number }>)
          : [];
        for (const item of restockItems) {
          if (item.id && item.order_qty && item.order_qty > 0) {
            try {
              await api.adjustInventoryItem(item.id, item.order_qty, 'Approved AI restock plan');
            } catch {
              // Ignore if item ID is a server default not in local store
            }
          }
        }
      }
      setDecisionState(decision);
      void queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
      void queryClient.invalidateQueries({ queryKey: ['orders'] });
      void queryClient.invalidateQueries({ queryKey: ['order-detail'] });
      void queryClient.invalidateQueries({ queryKey: ['members'] });
      void queryClient.invalidateQueries({ queryKey: ['ledgers'] });
      void queryClient.invalidateQueries({ queryKey: ['announcements'] });
      void queryClient.invalidateQueries({ queryKey: ['inventory'] });
      void queryClient.invalidateQueries({ queryKey: ['audit'] });
      if (decision === 'approved') {
        void speakText({
          text: isTa
            ? 'பணிப்பாய்வு வெற்றிகரமாக செயல்படுத்தப்பட்டது.'
            : 'Workflow approved and executed across your SHG.',
          language: locale,
          api: isOnline ? api : undefined,
        });
      }
    } catch (err) {
      setDecisionState('idle');
      if (err instanceof ApiError) {
        setErrorText(isTa ? err.messageTa : err.message);
      } else {
        setErrorText(err instanceof Error ? err.message : String(err));
      }
    }
  }

  const preview = result?.preview ?? {};
  const moves = Array.isArray(preview.moves)
    ? (preview.moves as Array<{ from_name?: string; to_name?: string; units?: number }>)
    : [];
  const batchEntries = Array.isArray(preview.entries)
    ? (preview.entries as Array<{ member_id: string; name: string; units: number; done_before?: number; allocated?: number }>)
    : [];
  const restockItems = Array.isArray(preview.restock_items)
    ? (preview.restock_items as Array<{ name: string; order_qty: number; unit: string; estimated_cost_paise: number }>)
    : [];
  const ann =
    preview.announcement && typeof preview.announcement === 'object'
      ? (preview.announcement as { text_ta?: string; text_en?: string })
      : null;
  const orderPrev =
    preview.order && typeof preview.order === 'object'
      ? (preview.order as {
          product_name?: string;
          buyer_name?: string;
          quantity?: number;
          order_value_paise?: number;
          deadline?: string;
        })
      : null;
  const costingPrev =
    preview.costing && typeof preview.costing === 'object'
      ? (preview.costing as { status?: string; unit_cost_paise?: number; suggested_price_per_unit_paise?: number })
      : null;
  const allocPrev = Array.isArray(preview.allocations)
    ? (preview.allocations as Array<{ member_id: string; name: string; units: number }>)
    : [];
  const csvText = typeof preview.csv === 'string' ? preview.csv : null;
  const csvFilename =
    typeof preview.filename === 'string' ? preview.filename : 'kuralvi_federation_report.csv';

  return (
    <section
      aria-label="AI Autopilot Workflows"
      data-testid="agent-autopilot-panel"
      className="k-card p-5"
    >
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2.5">
          <span
            className="inline-flex h-9 w-9 items-center justify-center rounded-xl"
            style={{ backgroundColor: 'var(--primary-50)', color: 'var(--primary-700)' }}
          >
            <Bot className="h-5 w-5" aria-hidden="true" />
          </span>
          <div>
            <h2 className="text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
              {isTa ? 'AI தானியங்கி முகவர் பணிப்பாய்வுகள் (10)' : 'AI Autopilot Workflows (10 Agents)'}
            </h2>
            <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
              {isTa
                ? 'பல படிகளை 1 தட்டலில் முடிக்கவும் அல்லது குரலில் பேசி அனைத்தையும் இயக்கவும்.'
                : 'Automate multi-step SHG operations in 1 tap — or start a live voice conversation.'}
            </p>
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          {onStartVoiceCall && (
            <button
              type="button"
              data-testid="autopilot-live-voice-btn"
              disabled={!isOnline}
              onClick={onStartVoiceCall}
              className="k-btn k-btn-primary h-9 px-3.5 text-xs shadow-xs"
            >
              <PhoneCall className="h-3.5 w-3.5" aria-hidden="true" />
              <span>{isTa ? 'நேரடி குரல் உரையாடல்' : 'Talk to Kuralvi Live'}</span>
            </button>
          )}
          <span
            className="inline-flex items-center gap-1 rounded-full px-2.5 py-1 text-[11px] font-bold"
            style={{ backgroundColor: 'var(--tile-mint)', color: 'var(--primary-700)' }}
          >
            <ShieldCheck className="h-3.5 w-3.5" aria-hidden="true" />
            {isTa ? 'மனித ஒப்புதல்' : 'Human-Approved'}
          </span>
        </div>
      </div>

      <div className="mt-3 flex flex-wrap gap-1.5">
        {(
          [
            { id: 'all', label: isTa ? 'அனைத்தும் (10)' : 'All Agents (10)' },
            { id: 'daily', label: isTa ? 'தினசரி செயல்பாடு (3)' : 'Daily Ops (3)' },
            { id: 'orders', label: isTa ? 'ஆர்டர் & சரக்கு (4)' : 'Orders & Stock (4)' },
            { id: 'money', label: isTa ? 'ஊதியம் & அறிக்கை (3)' : 'Money & Reports (3)' },
          ] as const
        ).map((tab) => (
          <button
            key={tab.id}
            type="button"
            onClick={() => setCategory(tab.id)}
            className="rounded-full border px-3 py-1 text-[11px] font-bold transition-colors"
            style={{
              backgroundColor: category === tab.id ? 'var(--primary-700)' : 'white',
              color: category === tab.id ? 'white' : 'var(--text-secondary)',
              borderColor: category === tab.id ? 'var(--primary-700)' : 'var(--border)',
            }}
          >
            {tab.label}
          </button>
        ))}
      </div>

      <div className="mt-3 grid grid-cols-1 gap-2.5 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5">
        {visibleCards.map((card) => {
          const isBusy = runningKind === card.id;
          const isSelected = result?.workflow === card.id || inputWorkflow === card.id;
          return (
            <button
              key={card.id}
              type="button"
              data-testid={`workflow-btn-${card.id}`}
              disabled={!isOnline || Boolean(runningKind)}
              onClick={() => handleCardClick(card)}
              className="flex flex-col justify-between rounded-2xl border p-3 text-left transition-all hover:-translate-y-0.5 hover:shadow-sm disabled:opacity-55"
              style={{
                backgroundColor: card.toneBg,
                borderColor: isSelected ? card.iconColor : card.toneBorder,
              }}
            >
              <div>
                <div className="flex items-center justify-between gap-1.5">
                  <span
                    className="inline-flex h-7 w-7 items-center justify-center rounded-xl bg-white shadow-xs"
                    style={{ color: card.iconColor }}
                  >
                    {isBusy ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : agentIcon(card.id)}
                  </span>
                  <span className="rounded-full bg-white/85 px-2 py-0.5 text-[10px] font-bold text-[#4B5852]">
                    {card.savesEn}
                  </span>
                </div>
                <div className="mt-2 text-xs font-bold" style={{ color: 'var(--text-primary)' }}>
                  {isTa ? card.titleTa : card.titleEn}
                </div>
                <div className="mt-0.5 text-[11px] leading-snug" style={{ color: 'var(--text-secondary)' }}>
                  {isTa ? card.descTa : card.descEn}
                </div>
              </div>
              <div
                className="mt-2 inline-flex items-center gap-1 text-[11px] font-bold"
                style={{ color: card.iconColor }}
              >
                <Sparkles className="h-3 w-3" aria-hidden="true" />
                <span>
                  {isBusy
                    ? isTa
                      ? 'இயங்குகிறது...'
                      : 'Running...'
                    : isTa
                      ? 'இயக்கு'
                      : 'Run Agent'}
                </span>
              </div>
            </button>
          );
        })}
      </div>

      {activeInputSpec && (
        <form
          onSubmit={handleInputSubmit}
          className="mt-3 flex flex-wrap items-center gap-2 rounded-2xl border bg-[#F5F9FF] p-3"
          style={{ borderColor: '#C7DCFA' }}
        >
          <button
            type="button"
            disabled={!isOnline || Boolean(runningKind) || micState === 'transcribing' || !voiceSupported}
            onClick={() => void handleInputMicToggle()}
            aria-label={micState === 'listening' ? 'Stop voice input' : 'Speak instruction'}
            className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-xl text-white disabled:opacity-45"
            style={{
              backgroundColor: micState === 'listening' ? 'var(--coral-500)' : '#2458B8',
            }}
          >
            {micState === 'listening' ? (
              <Square className="h-4 w-4 fill-current" />
            ) : micState === 'transcribing' ? (
              <Loader2 className="h-4 w-4 animate-spin" />
            ) : (
              <Mic className="h-4 w-4" />
            )}
          </button>
          <input
            data-testid={`workflow-input-${activeInputSpec.id}`}
            value={instructionText}
            onChange={(e) => setInstructionText(e.target.value)}
            placeholder={isTa ? activeInputSpec.placeholderTa : activeInputSpec.placeholderEn}
            className="k-input h-10 min-w-[240px] flex-1 bg-white text-xs"
          />
          <button
            type="submit"
            disabled={!isOnline || Boolean(runningKind)}
            data-testid="workflow-input-submit"
            className="k-btn k-btn-primary h-10 px-4 text-xs"
          >
            {runningKind === activeInputSpec.id ? (
              <>
                <Loader2 className="h-3.5 w-3.5 animate-spin" />
                Running...
              </>
            ) : (
              <>
                <Sparkles className="h-3.5 w-3.5" />
                {activeInputSpec.id === 'voice_batch_progress'
                  ? isTa
                    ? 'பணிகளைப் பிரி'
                    : 'Parse & Validate'
                  : isTa
                    ? 'ஆர்டர் திட்டமிடு'
                    : 'Cost & Allocate'}
              </>
            )}
          </button>
        </form>
      )}

      {errorText && (
        <div
          className="mt-3 flex items-center gap-2 rounded-xl px-3 py-2 text-xs font-semibold"
          style={{ backgroundColor: '#FDE8E5', color: '#C94335' }}
        >
          <AlertTriangle className="h-4 w-4 shrink-0" aria-hidden="true" />
          <span>{errorText}</span>
        </div>
      )}

      {result && (
        <div
          data-testid="workflow-result-card"
          className="mt-4 rounded-2xl border bg-[#FAFBF9] p-4"
          style={{ borderColor: 'var(--primary-200)' }}
        >
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div>
              <div className="flex flex-wrap items-center gap-2">
                <h3 className="text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
                  {isTa ? result.title_ta : result.title_en}
                </h3>
                {result.clicks_saved > 0 && (
                  <span
                    className="rounded-full px-2 py-0.5 text-[10px] font-bold"
                    style={{ backgroundColor: 'var(--tile-mint)', color: 'var(--primary-700)' }}
                  >
                    Saved ~{result.clicks_saved} manual steps
                  </span>
                )}
              </div>
              <p className="mt-1 text-xs" style={{ color: 'var(--text-secondary)' }}>
                {isTa ? result.summary_ta : result.summary_en}
              </p>
            </div>
            <div className="flex items-center gap-1.5">
              {csvText && (
                <button
                  type="button"
                  onClick={() => handleDownloadCsv(csvText, csvFilename)}
                  className="inline-flex items-center gap-1 rounded-full border bg-white px-2.5 py-1 text-xs font-semibold hover:bg-black/5"
                  style={{ borderColor: 'var(--border)', color: 'var(--primary-700)' }}
                >
                  <Download className="h-3.5 w-3.5" aria-hidden="true" />
                  <span>CSV</span>
                </button>
              )}
              <button
                type="button"
                onClick={handleSpeakSummary}
                className="inline-flex items-center gap-1 rounded-full border bg-white px-2.5 py-1 text-xs font-semibold hover:bg-black/5"
                style={{ borderColor: 'var(--border)', color: 'var(--primary-700)' }}
              >
                {speaking ? (
                  <>
                    <Square className="h-3 w-3 fill-current" />
                    <span>{isTa ? 'நிறுத்து' : 'Stop'}</span>
                  </>
                ) : (
                  <>
                    <Volume2 className="h-3.5 w-3.5" />
                    <span>{isTa ? 'கேள்' : 'Listen'}</span>
                  </>
                )}
              </button>
              <button
                type="button"
                aria-label="Close workflow result"
                onClick={() => {
                  stopSpeaking();
                  setResult(null);
                }}
                className="rounded-lg p-1 hover:bg-black/5"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
          </div>

          <ol className="mt-3 grid grid-cols-1 gap-2 md:grid-cols-3">
            {result.steps.map((step, idx) => (
              <li
                key={`${step.agent}_${idx}`}
                className="rounded-xl border bg-white p-2.5 text-xs"
                style={{ borderColor: 'var(--border)' }}
              >
                <div className="flex items-center gap-1.5 font-bold" style={{ color: 'var(--primary-700)' }}>
                  <CheckCircle2 className="h-3.5 w-3.5 shrink-0" aria-hidden="true" />
                  <span>{step.agent}</span>
                </div>
                <div className="mt-1 font-semibold" style={{ color: 'var(--text-primary)' }}>
                  {isTa ? step.label_ta : step.label_en}
                </div>
                <div className="mt-0.5 text-[11px] leading-snug" style={{ color: 'var(--text-secondary)' }}>
                  {isTa ? step.detail_ta : step.detail_en}
                </div>
              </li>
            ))}
          </ol>

          {(moves.length > 0 || batchEntries.length > 0 || restockItems.length > 0 || orderPrev || ann) && (
            <div className="mt-3 grid grid-cols-1 gap-3 md:grid-cols-2">
              {batchEntries.length > 0 && (
                <div className="rounded-xl border bg-white p-3" style={{ borderColor: 'var(--border)' }}>
                  <div className="text-[11px] font-bold uppercase tracking-wide" style={{ color: 'var(--text-secondary)' }}>
                    Validated Batch Progress Entries
                  </div>
                  <ul className="mt-2 space-y-1 text-xs">
                    {batchEntries.map((e) => (
                      <li key={e.member_id} className="flex items-center justify-between rounded-lg bg-[#EEF7F2] px-2.5 py-1">
                        <span className="font-semibold">{e.name}</span>
                        <span className="font-bold text-[#0F6E55]">+{e.units} units</span>
                      </li>
                    ))}
                  </ul>
                </div>
              )}

              {moves.length > 0 && (
                <div className="rounded-xl border bg-white p-3" style={{ borderColor: 'var(--border)' }}>
                  <div className="text-[11px] font-bold uppercase tracking-wide" style={{ color: 'var(--text-secondary)' }}>
                    Planned Unit Transfers
                  </div>
                  <ul className="mt-2 space-y-1 text-xs">
                    {moves.map((m, i) => (
                      <li key={i} className="flex items-center justify-between rounded-lg bg-[#F6F8F7] px-2.5 py-1">
                        <span>{m.from_name} → {m.to_name}</span>
                        <span className="font-bold text-[#0F6E55]">{m.units} units</span>
                      </li>
                    ))}
                  </ul>
                </div>
              )}

              {restockItems.length > 0 && (
                <div className="rounded-xl border bg-white p-3" style={{ borderColor: 'var(--border)' }}>
                  <div className="text-[11px] font-bold uppercase tracking-wide" style={{ color: 'var(--text-secondary)' }}>
                    Materials to Reorder
                  </div>
                  <ul className="mt-2 space-y-1 text-xs">
                    {restockItems.map((r, i) => (
                      <li key={i} className="flex items-center justify-between rounded-lg bg-[#FFF7EB] px-2.5 py-1">
                        <span>{r.name} (+{r.order_qty} {r.unit})</span>
                        <span className="font-bold text-[#B45309]">{formatPaiseInr(r.estimated_cost_paise)}</span>
                      </li>
                    ))}
                  </ul>
                </div>
              )}

              {orderPrev && (
                <div className="rounded-xl border bg-white p-3" style={{ borderColor: 'var(--border)' }}>
                  <div className="flex items-center justify-between gap-2">
                    <span className="text-[11px] font-bold uppercase tracking-wide" style={{ color: 'var(--text-secondary)' }}>
                      Order & Deterministic Costing
                    </span>
                    {costingPrev?.status && (
                      <span
                        className="rounded-full px-2 py-0.5 text-[10px] font-bold"
                        style={{
                          backgroundColor: costingPrev.status === 'OK' ? 'var(--success-100)' : '#FEF3C7',
                          color: costingPrev.status === 'OK' ? 'var(--success-500)' : '#92400E',
                        }}
                      >
                        Margin: {costingPrev.status}
                      </span>
                    )}
                  </div>
                  <div className="mt-1.5 text-xs font-bold" style={{ color: 'var(--text-primary)' }}>
                    {orderPrev.quantity} × {orderPrev.product_name} ({orderPrev.buyer_name})
                  </div>
                  <div className="mt-0.5 text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                    Value {formatPaiseInr(orderPrev.order_value_paise ?? 0)} · Due {orderPrev.deadline}
                  </div>
                  {allocPrev.length > 0 && (
                    <div className="mt-2 flex flex-wrap gap-1">
                      {allocPrev.slice(0, 8).map((a) => (
                        <span
                          key={a.member_id}
                          className="rounded-full bg-[#EEF7F2] px-2 py-0.5 text-[10px] font-semibold text-[#0F6E55]"
                        >
                          {a.name}: {a.units}
                        </span>
                      ))}
                      {allocPrev.length > 8 && (
                        <span className="rounded-full bg-[#F3F4F6] px-2 py-0.5 text-[10px] font-semibold text-[#5C6862]">
                          +{allocPrev.length - 8} members
                        </span>
                      )}
                    </div>
                  )}
                </div>
              )}

              {ann && (ann.text_en || ann.text_ta) && (
                <div className="rounded-xl border bg-white p-3" style={{ borderColor: 'var(--border)' }}>
                  <div className="flex items-center gap-1.5 text-[11px] font-bold uppercase tracking-wide" style={{ color: 'var(--text-secondary)' }}>
                    <BarChart3 className="h-3.5 w-3.5" aria-hidden="true" />
                    <span>Bilingual Message / Summary</span>
                  </div>
                  {ann.text_en && <p className="mt-1.5 text-xs" style={{ color: 'var(--text-primary)' }}>{ann.text_en}</p>}
                  {ann.text_ta && ann.text_ta !== ann.text_en && (
                    <p className="mt-1 text-xs" style={{ color: 'var(--text-secondary)' }}>{ann.text_ta}</p>
                  )}
                </div>
              )}
            </div>
          )}

          {result.proposal_id && (
            <div className="mt-3.5 flex flex-wrap items-center justify-between gap-2 border-t pt-3" style={{ borderColor: 'var(--border)' }}>
              {decisionState === 'approved' ? (
                <div
                  data-testid="workflow-approved-banner"
                  className="inline-flex items-center gap-1.5 rounded-full px-3 py-1.5 text-xs font-bold"
                  style={{ backgroundColor: 'var(--success-100)', color: 'var(--success-500)' }}
                >
                  <CheckCircle2 className="h-4 w-4" aria-hidden="true" />
                  <span>
                    {isTa
                      ? 'பணிப்பாய்வு ஏற்கப்பட்டு செயல்படுத்தப்பட்டது ✓'
                      : 'Approved & executed — dashboard updated live ✓'}
                  </span>
                </div>
              ) : decisionState === 'dismissed' ? (
                <span className="text-xs font-semibold" style={{ color: 'var(--text-secondary)' }}>
                  {isTa ? 'பரிந்துரை நிராகரிக்கப்பட்டது.' : 'Workflow proposal dismissed.'}
                </span>
              ) : (
                <div className="flex flex-wrap items-center gap-2">
                  <button
                    type="button"
                    data-testid="workflow-approve-btn"
                    disabled={decisionState === 'applying'}
                    onClick={() => void handleDecision('approved')}
                    className="k-btn k-btn-primary h-9 px-4 text-xs"
                  >
                    {decisionState === 'applying' ? (
                      <>
                        <Loader2 className="h-3.5 w-3.5 animate-spin" />
                        Applying...
                      </>
                    ) : (
                      <>
                        <Check className="h-3.5 w-3.5" aria-hidden="true" />
                        <span>{isTa ? result.action_label_ta : result.action_label_en}</span>
                      </>
                    )}
                  </button>
                  <button
                    type="button"
                    data-testid="workflow-dismiss-btn"
                    disabled={decisionState === 'applying'}
                    onClick={() => void handleDecision('dismissed')}
                    className="k-btn k-btn-ghost h-9 px-3 text-xs"
                  >
                    {isTa ? 'வேண்டாம்' : 'Dismiss'}
                  </button>
                </div>
              )}
              <span className="text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                {result.provider === 'groq' ? 'Groq + Deterministic Engine' : 'Deterministic Engine'}
              </span>
            </div>
          )}
        </div>
      )}
    </section>
  );
}
