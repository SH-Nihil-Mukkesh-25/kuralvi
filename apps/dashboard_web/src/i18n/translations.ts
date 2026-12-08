import type { Locale } from '../context/AppContext';

export interface Translations {
  brandTitle: string;
  brandSubtitle: string;
  empoweringTagline: string;
  nav: {
    dashboard: string;
    orders: string;
    members: string;
    finance: string;
    approvals: string;
    announcements: string;
    inventory: string;
    reports: string;
    audit: string;
    settings: string;
  };
  topbar: {
    simulatedUpiBanner: string;
    searchPlaceholder: string;
    lastSynced: string;
    online: string;
    offline: string;
    signOut: string;
    roleLabel: string;
  };
  w01: {
    title: string;
    subtitle: string;
    leaderOnlyBadge: string;
    usernameLabel: string;
    usernamePlaceholder: string;
    passwordLabel: string;
    passwordPlaceholder: string;
    signIn: string;
    signingIn: string;
  };
  w02: {
    title: string;
    refreshLabel: string;
    kpiActiveOrders: string;
    kpiProgress: string;
    kpiEarnings: string;
    kpiPending: string;
    productionTitle: string;
    agentInbox: string;
    noProposals: string;
    recentActivity: string;
    fullAudit: string;
    noAudit: string;
  };
  w03: {
    title: string;
    allStatuses: string;
    inProgress: string;
    paid: string;
    completed: string;
    draft: string;
    searchPlaceholder: string;
  };
  w05: {
    title: string;
    allMembers: string;
  };
  w06: {
    title: string;
    verify: string;
    verifying: string;
    verifiedBadge: string;
    unverifiedBadge: string;
    waterfallTitle: string;
  };
  w07: {
    title: string;
    releaseBtn: string;
    releasing: string;
    txnsTitle: string;
  };
  w08: {
    title: string;
    copyCsv: string;
    copied: string;
    downloadCsv: string;
  };
  w09: {
    title: string;
    disabledOffline: string;
    disabledConsent: string;
    askPlaceholder: string;
    sendToPhone: string;
    sentToPhone: string;
  };
  w10: {
    title: string;
  };
  w11: {
    title: string;
    connectivityTitle: string;
    onlineDesc: string;
    offlineDesc: string;
    apiBaseUrlLabel: string;
    disclosuresHeading: string;
  };
}

const en: Translations = {
  brandTitle: 'Kuralvi · குரல்வி',
  brandSubtitle: 'SHG Business Assistant',
  empoweringTagline: 'Empowering Women Collectives',
  nav: {
    dashboard: 'Home',
    orders: 'Clients & Orders',
    members: 'Members & Work',
    finance: 'Payments & Ledger',
    approvals: 'Approvals',
    announcements: 'Group Chat',
    inventory: 'Inventory',
    reports: 'Analytics & Reports',
    audit: 'Activity log',
    settings: 'Settings',
  },
  topbar: {
    simulatedUpiBanner: 'Simulated UPI — no real money moved',
    searchPlaceholder: 'Search orders, members, reports…',
    lastSynced: 'Last synced',
    online: 'Online',
    offline: 'Offline',
    signOut: 'Sign out',
    roleLabel: 'Group Leader',
  },
  w01: {
    title: 'Kuralvi Web · குரல்வி',
    subtitle: 'SHG Group Leader Console',
    leaderOnlyBadge: 'Group Leader Portal',
    usernameLabel: 'Username',
    usernamePlaceholder: 'kavitha@mullai.shg',
    passwordLabel: 'Password',
    passwordPlaceholder: 'kuralvi@123',
    signIn: 'Sign In',
    signingIn: 'Signing in...',
  },
  w02: {
    title: 'Vanakkam',
    refreshLabel: 'Refresh (15s auto-poll)',
    kpiActiveOrders: 'Active Orders',
    kpiProgress: 'Group Progress',
    kpiEarnings: 'Total Earnings (Month)',
    kpiPending: 'Pending Payments',
    productionTitle: 'Production Progress & Forecast',
    agentInbox: 'AI Recommendations',
    noProposals: 'No pending AI recommendations.',
    recentActivity: 'Recent Activity',
    fullAudit: 'Full Audit →',
    noAudit: 'No audit entries yet.',
  },
  w03: {
    title: 'Clients & Orders',
    allStatuses: 'All statuses',
    inProgress: 'In Progress',
    paid: 'Paid',
    completed: 'Completed',
    draft: 'New / Draft',
    searchPlaceholder: 'Search by order ID, client, or product…',
  },
  w05: {
    title: 'Members & Work',
    allMembers: 'All members',
  },
  w06: {
    title: 'Payments & Ledger',
    verify: 'Verify',
    verifying: 'Verifying...',
    verifiedBadge: 'Verified ✓',
    unverifiedBadge: 'Unverified / Mismatch',
    waterfallTitle: 'Pool Waterfall Breakdown',
  },
  w07: {
    title: 'Approvals & Payout',
    releaseBtn: 'Release Payout (Simulated UPI)',
    releasing: 'Releasing...',
    txnsTitle: 'Payout Batch Transactions (Simulated UPI)',
  },
  w08: {
    title: 'Analytics & Reports',
    copyCsv: 'Copy CSV',
    copied: 'Copied!',
    downloadCsv: 'Download CSV',
  },
  w09: {
    title: 'AI Coordinator',
    disabledOffline: 'AI Coordinator disabled while offline.',
    disabledConsent: 'AI Coordinator disabled: Cloud AI consent required (Settings).',
    askPlaceholder: 'Ask in Tamil or English...',
    sendToPhone: "Send to leader's phone for approval",
    sentToPhone: "Sent to leader's phone",
  },
  w10: {
    title: 'Activity log',
  },
  w11: {
    title: 'Settings & Disclosures',
    connectivityTitle: 'Dashboard Connectivity',
    onlineDesc: 'Online — polling /v1/dashboard/summary every 15s',
    offlineDesc: 'Offline simulation — payout & AI chat disabled',
    apiBaseUrlLabel: 'Backend API Base URL',
    disclosuresHeading: 'Disclosures — Simulated Integrations & Cloud AI Data Use',
  },
};

const ta: Translations = {
  brandTitle: 'Kuralvi · குரல்வி',
  brandSubtitle: 'மகளிர் குழு வணிக உதவியாளர்',
  empoweringTagline: 'மகளிர் கூட்டமைப்பு வலுப்படுத்தல்',
  nav: {
    dashboard: 'முகப்பு',
    orders: 'வாடிக்கையாளர் & ஆர்டர்கள்',
    members: 'உறுப்பினர்கள் & பணி',
    finance: 'பணம் & கணக்கு',
    approvals: 'ஒப்புதல்கள்',
    announcements: 'குழு உரையாடல்',
    inventory: 'சரக்கு மேலாண்மை',
    reports: 'பகுப்பாய்வு & அறிக்கைகள்',
    audit: 'செயல்பாட்டுப் பதிவு',
    settings: 'அமைப்புகள்',
  },
  topbar: {
    simulatedUpiBanner: 'மாதிரி UPI — உண்மையான பணம் மாற்றப்படாது',
    searchPlaceholder: 'ஆர்டர்கள், உறுப்பினர்கள், அறிக்கைகள் தேடுக…',
    lastSynced: 'கடைசி ஒத்திசைவு',
    online: 'இணைப்பில்',
    offline: 'ஆஃப்லைன்',
    signOut: 'வெளியேறு',
    roleLabel: 'குழு தலைவர்',
  },
  w01: {
    title: 'குரல்வி வலை · Kuralvi Web',
    subtitle: 'மகளிர் குழு தலைவர் கட்டுப்பாட்டு தளம்',
    leaderOnlyBadge: 'குழு தலைவர் தளம்',
    usernameLabel: 'பயனர் பெயர்',
    usernamePlaceholder: 'kavitha@mullai.shg',
    passwordLabel: 'கடவுச்சொல்',
    passwordPlaceholder: 'kuralvi@123',
    signIn: 'உள்நுழைக',
    signingIn: 'உள்நுழைகிறது...',
  },
  w02: {
    title: 'வணக்கம்',
    refreshLabel: 'புதுப்பி (15 வினாடி)',
    kpiActiveOrders: 'செயலில் உள்ள ஆர்டர்கள்',
    kpiProgress: 'குழு முன்னேற்றம்',
    kpiEarnings: 'மாத வருமானம்',
    kpiPending: 'நிலுவைத் தொகை',
    productionTitle: 'உறுப்பினர் உற்பத்தி & கணிப்பு',
    agentInbox: 'AI பரிந்துரைகள்',
    noProposals: 'நிலுவையில் உள்ள பரிந்துரைகள் இல்லை.',
    recentActivity: 'சமீபத்திய செயல்பாடுகள்',
    fullAudit: 'முழு தணிக்கை →',
    noAudit: 'தணிக்கை பதிவுகள் இல்லை.',
  },
  w03: {
    title: 'வாடிக்கையாளர் & ஆர்டர்கள்',
    allStatuses: 'அனைத்து நிலைகள்',
    inProgress: 'செயல்பாட்டில்',
    paid: 'செலுத்தப்பட்டது',
    completed: 'முடிந்தது',
    draft: 'புதிய / வரைவு',
    searchPlaceholder: 'ஆர்டர் எண், வாடிக்கையாளர், பொருள் தேடுக…',
  },
  w05: {
    title: 'உறுப்பினர்கள் & பணி',
    allMembers: 'அனைத்து உறுப்பினர்கள்',
  },
  w06: {
    title: 'பணம் & பட்டுவாடா கணக்கு',
    verify: 'சரிபார்',
    verifying: 'சரிபார்க்கிறது...',
    verifiedBadge: 'சரிபார்க்கப்பட்டது ✓',
    unverifiedBadge: 'சரிபார்க்கப்படவில்லை',
    waterfallTitle: 'பட்டுவாடா நிதி பிரிவு',
  },
  w07: {
    title: 'குழு ஒப்புதல் & பட்டுவாடா',
    releaseBtn: 'பட்டுவாடா வெளியிடு (Simulated UPI)',
    releasing: 'வெளியிடுகிறது...',
    txnsTitle: 'பட்டுவாடா பரிவர்த்தனைகள் (Simulated UPI)',
  },
  w08: {
    title: 'பகுப்பாய்வு & அறிக்கைகள்',
    copyCsv: 'CSV நகலெடு',
    copied: 'நகலெடுக்கப்பட்டது!',
    downloadCsv: 'CSV பதிவிறக்கு',
  },
  w09: {
    title: 'AI ஒருங்கிணைப்பாளர்',
    disabledOffline: 'ஆஃப்லைன் நிலையில் AI ஒருங்கிணைப்பாளர் முடக்கப்பட்டுள்ளது.',
    disabledConsent: 'மேகக்கணி AI அனுமதி தேவை (அமைப்புகள்).',
    askPlaceholder: 'தமிழ் / English கேள்வி...',
    sendToPhone: 'தலைவர் தொலைபேசிக்கு அனுப்புக',
    sentToPhone: 'தலைவர் தொலைபேசிக்கு அனுப்பப்பட்டது',
  },
  w10: {
    title: 'செயல்பாட்டுப் பதிவு',
  },
  w11: {
    title: 'அமைப்புகள் & வெளிப்படைத்தன்மை',
    connectivityTitle: 'டாஷ்போர்டு இணைப்பு',
    onlineDesc: 'இணைப்பில் — 15 வினாடிகளுக்கு ஒருமுறை புதுப்பிக்கப்படும்',
    offlineDesc: 'ஆஃப்லைன் மாதிரி — பட்டுவாடா & AI முடக்கப்பட்டுள்ளது',
    apiBaseUrlLabel: 'Backend API முகவரி',
    disclosuresHeading: 'வெளிப்படைத்தன்மை — மாதிரி சேவைகள் & AI தரவு பயன்பாடு',
  },
};

export function getTranslations(locale: Locale): Translations {
  return locale === 'ta' ? ta : en;
}
