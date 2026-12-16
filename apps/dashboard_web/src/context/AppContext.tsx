import { useQueryClient } from '@tanstack/react-query';
import React, { createContext, useCallback, useContext, useMemo, useRef, useState } from 'react';
import { HttpDashboardApiClient, type DashboardApiClient } from '../api/client';
import { LocalDemoApiClient, resetLocalDemoState } from '../api/localDemoClient';

import type { WorkflowRunResultDto } from '../api/types';

export type Locale = 'en' | 'ta';

export interface WebAuthSession {
  accessToken: string;
  profileId: string;
  groupId: string;
  role: string;
  displayName: string;
}

export interface W09ChatMessage {
  id: string;
  isUser: boolean;
  textTa: string;
  textEn: string;
  timestampMs: number;
  citations: string[];
  suggestPlan: Record<string, unknown> | null;
  proposalId: string | null;
  toolsUsed?: string[];
  workflowResult?: WorkflowRunResultDto | null;
  proposalDecision?: 'approved' | 'dismissed';
  provider?: string;
  sentToPhone: boolean;
}

const SESSION_STORAGE_KEY = 'kuralvi_web_session';
const LOCAL_MODE_KEY = 'kuralvi_web_local_mode';

function loadInitialSession(): WebAuthSession | null {
  try {
    const raw = window.sessionStorage.getItem(SESSION_STORAGE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<WebAuthSession>;
    if (
      typeof parsed.accessToken === 'string' &&
      typeof parsed.profileId === 'string' &&
      typeof parsed.groupId === 'string' &&
      parsed.role === 'leader' &&
      typeof parsed.displayName === 'string'
    ) {
      return parsed as WebAuthSession;
    }
    return null;
  } catch {
    return null;
  }
}

function loadInitialLocalMode(): boolean {
  try {
    return window.sessionStorage.getItem(LOCAL_MODE_KEY) === 'true';
  } catch {
    return false;
  }
}

export interface AppContextValue {
  session: WebAuthSession | null;
  setSession: (next: WebAuthSession | null) => void;
  isLocalMode: boolean;
  enterLocalMode: () => void;
  resetLocalData: () => void;
  locale: Locale;
  setLocale: (loc: Locale) => void;
  isOnline: boolean;
  setIsOnline: (online: boolean) => void;
  apiBaseUrl: string;
  pollingIntervalMs: number;
  api: DashboardApiClient;
  chatMessages: W09ChatMessage[];
  addChatMessage: (msg: W09ChatMessage) => void;
  markSentToPhone: (id: string) => void;
  markProposalDecision: (id: string, decision: 'approved' | 'dismissed') => void;
  lastAiProvider: string | null;
  setLastAiProvider: (provider: string | null) => void;
  clearChat: () => void;
}

const AppContext = createContext<AppContextValue | null>(null);

export interface AppProviderProps {
  children: React.ReactNode;
  apiClient?: DashboardApiClient;
  initialSession?: WebAuthSession | null;
  initialLocale?: Locale;
  initialOnline?: boolean;
  pollingIntervalMs?: number;
  apiBaseUrl?: string;
}

export function AppProvider({
  children,
  apiClient,
  initialSession,
  initialLocale = 'en',
  initialOnline = true,
  pollingIntervalMs = 15000,
  apiBaseUrl = import.meta.env.VITE_API_BASE_URL ?? 'http://localhost:8000',
}: AppProviderProps) {
  const queryClient = useQueryClient();
  const [session, setSessionState] = useState<WebAuthSession | null>(() =>
    initialSession !== undefined ? initialSession : loadInitialSession(),
  );
  const [isLocalMode, setIsLocalMode] = useState<boolean>(() => loadInitialLocalMode());
  const [locale, setLocale] = useState<Locale>(initialLocale);
  const [isOnline, setIsOnline] = useState<boolean>(initialOnline);
  const [chatMessages, setChatMessages] = useState<W09ChatMessage[]>([]);
  const [lastAiProvider, setLastAiProvider] = useState<string | null>(null);

  const sessionRef = useRef<WebAuthSession | null>(session);
  sessionRef.current = session;

  const setSession = useCallback((next: WebAuthSession | null) => {
    sessionRef.current = next;
    setSessionState(next);
    if (!next) {
      setIsLocalMode(false);
      try {
        window.sessionStorage.removeItem(LOCAL_MODE_KEY);
      } catch {
        // Ignore storage errors
      }
    }
    try {
      if (next) {
        window.sessionStorage.setItem(SESSION_STORAGE_KEY, JSON.stringify(next));
      } else {
        window.sessionStorage.removeItem(SESSION_STORAGE_KEY);
      }
    } catch {
      // Ignore storage errors in restricted environments
    }
  }, []);

  const enterLocalMode = useCallback(() => {
    setIsLocalMode(true);
    try {
      window.sessionStorage.setItem(LOCAL_MODE_KEY, 'true');
    } catch {
      // Ignore
    }
    const localSession: WebAuthSession = {
      accessToken: 'local_leader_jwt',
      profileId: 'mem_kavitha',
      groupId: 'grp_mullai',
      role: 'leader',
      displayName: 'Kavitha',
    };
    sessionRef.current = localSession;
    setSessionState(localSession);
    try {
      window.sessionStorage.setItem(SESSION_STORAGE_KEY, JSON.stringify(localSession));
    } catch {
      // Ignore
    }
  }, []);

  const resetLocalData = useCallback(() => {
    resetLocalDemoState();
    void queryClient.invalidateQueries();
  }, [queryClient]);

  const api = useMemo<DashboardApiClient>(() => {
    if (apiClient) return apiClient;
    if (isLocalMode) return new LocalDemoApiClient();
    return new HttpDashboardApiClient({
      baseUrl: apiBaseUrl,
      getAccessToken: () => sessionRef.current?.accessToken ?? null,
    });
  }, [apiClient, isLocalMode, apiBaseUrl]);

  const addChatMessage = useCallback((msg: W09ChatMessage) => {
    setChatMessages((prev) => [...prev, msg]);
  }, []);

  const markSentToPhone = useCallback((id: string) => {
    setChatMessages((prev) =>
      prev.map((m) => (m.id === id ? { ...m, sentToPhone: true } : m)),
    );
  }, []);

  const markProposalDecision = useCallback(
    (id: string, decision: 'approved' | 'dismissed') => {
      setChatMessages((prev) =>
        prev.map((m) => (m.id === id ? { ...m, proposalDecision: decision } : m)),
      );
    },
    [],
  );

  const clearChat = useCallback(() => {
    setChatMessages([]);
    setLastAiProvider(null);
  }, []);

  const value = useMemo<AppContextValue>(
    () => ({
      session,
      setSession,
      isLocalMode,
      enterLocalMode,
      resetLocalData,
      locale,
      setLocale,
      isOnline,
      setIsOnline,
      apiBaseUrl,
      pollingIntervalMs,
      api,
      chatMessages,
      addChatMessage,
      markSentToPhone,
      markProposalDecision,
      lastAiProvider,
      setLastAiProvider,
      clearChat,
    }),
    [
      session,
      setSession,
      isLocalMode,
      enterLocalMode,
      resetLocalData,
      locale,
      isOnline,
      apiBaseUrl,
      pollingIntervalMs,
      api,
      chatMessages,
      addChatMessage,
      markSentToPhone,
      markProposalDecision,
      lastAiProvider,
      clearChat,
    ],
  );

  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
}

// eslint-disable-next-line react-refresh/only-export-components
export function useApp(): AppContextValue {
  const ctx = useContext(AppContext);
  if (!ctx) {
    throw new Error('useApp must be used inside AppProvider');
  }
  return ctx;
}
