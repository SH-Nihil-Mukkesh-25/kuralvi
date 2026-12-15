import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ta.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of KuralviLocalizations
/// returned by `KuralviLocalizations.of(context)`.
///
/// Applications need to include `KuralviLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: KuralviLocalizations.localizationsDelegates,
///   supportedLocales: KuralviLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the KuralviLocalizations.supportedLocales
/// property.
abstract class KuralviLocalizations {
  KuralviLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static KuralviLocalizations of(BuildContext context) {
    return Localizations.of<KuralviLocalizations>(
      context,
      KuralviLocalizations,
    )!;
  }

  static const LocalizationsDelegate<KuralviLocalizations> delegate =
      _KuralviLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ta'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In ta, this message translates to:
  /// **'குரல்வி'**
  String get appTitle;

  /// No description provided for @chooseLanguageTitle.
  ///
  /// In ta, this message translates to:
  /// **'மொழியைத் தேர்வு செய்யவும்'**
  String get chooseLanguageTitle;

  /// No description provided for @languageTamil.
  ///
  /// In ta, this message translates to:
  /// **'தமிழ்'**
  String get languageTamil;

  /// No description provided for @languageEnglish.
  ///
  /// In ta, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @navHome.
  ///
  /// In ta, this message translates to:
  /// **'முகப்பு'**
  String get navHome;

  /// No description provided for @navWork.
  ///
  /// In ta, this message translates to:
  /// **'வேலை'**
  String get navWork;

  /// No description provided for @navOrders.
  ///
  /// In ta, this message translates to:
  /// **'ஆர்டர்கள்'**
  String get navOrders;

  /// No description provided for @navEarnings.
  ///
  /// In ta, this message translates to:
  /// **'சம்பளம்'**
  String get navEarnings;

  /// No description provided for @navGroup.
  ///
  /// In ta, this message translates to:
  /// **'குழு'**
  String get navGroup;

  /// No description provided for @navMore.
  ///
  /// In ta, this message translates to:
  /// **'மேலும்'**
  String get navMore;

  /// No description provided for @navSpeak.
  ///
  /// In ta, this message translates to:
  /// **'பேச'**
  String get navSpeak;

  /// No description provided for @micTapToSpeak.
  ///
  /// In ta, this message translates to:
  /// **'பேச அழுத்தவும்'**
  String get micTapToSpeak;

  /// No description provided for @micListening.
  ///
  /// In ta, this message translates to:
  /// **'கேட்கிறது...'**
  String get micListening;

  /// No description provided for @micProcessing.
  ///
  /// In ta, this message translates to:
  /// **'புரிந்துகொள்கிறது...'**
  String get micProcessing;

  /// No description provided for @micErrorRetry.
  ///
  /// In ta, this message translates to:
  /// **'மறுபடியும் சொல்லுங்கள்'**
  String get micErrorRetry;

  /// No description provided for @readAloud.
  ///
  /// In ta, this message translates to:
  /// **'படிச்சு காட்டு'**
  String get readAloud;

  /// No description provided for @suggestedByKuralvi.
  ///
  /// In ta, this message translates to:
  /// **'குரல்வி பரிந்துரை'**
  String get suggestedByKuralvi;

  /// No description provided for @approve.
  ///
  /// In ta, this message translates to:
  /// **'அனுமதி'**
  String get approve;

  /// No description provided for @edit.
  ///
  /// In ta, this message translates to:
  /// **'திருத்து'**
  String get edit;

  /// No description provided for @notNow.
  ///
  /// In ta, this message translates to:
  /// **'இப்போது வேண்டாம்'**
  String get notNow;

  /// No description provided for @confirm.
  ///
  /// In ta, this message translates to:
  /// **'சரி'**
  String get confirm;

  /// No description provided for @cancel.
  ///
  /// In ta, this message translates to:
  /// **'ரத்து'**
  String get cancel;

  /// No description provided for @whyQuestion.
  ///
  /// In ta, this message translates to:
  /// **'ஏன்?'**
  String get whyQuestion;

  /// No description provided for @syncSavedLocally.
  ///
  /// In ta, this message translates to:
  /// **'போனில் சேமிக்கப்பட்டது'**
  String get syncSavedLocally;

  /// No description provided for @syncQueued.
  ///
  /// In ta, this message translates to:
  /// **'அனுப்ப காத்திருக்கிறது'**
  String get syncQueued;

  /// No description provided for @syncSynced.
  ///
  /// In ta, this message translates to:
  /// **'சேமிக்கப்பட்டது'**
  String get syncSynced;

  /// No description provided for @syncDelivered.
  ///
  /// In ta, this message translates to:
  /// **'அவர் போனில் சேர்ந்தது'**
  String get syncDelivered;

  /// No description provided for @statusOnTrack.
  ///
  /// In ta, this message translates to:
  /// **'சரியான வேகம்'**
  String get statusOnTrack;

  /// No description provided for @statusBehind.
  ///
  /// In ta, this message translates to:
  /// **'பின்தங்கியுள்ளது'**
  String get statusBehind;

  /// No description provided for @statusPaidSimulated.
  ///
  /// In ta, this message translates to:
  /// **'செலுத்தப்பட்டது (மாதிரி)'**
  String get statusPaidSimulated;

  /// No description provided for @statusWaiting.
  ///
  /// In ta, this message translates to:
  /// **'காத்திருக்கிறது'**
  String get statusWaiting;

  /// No description provided for @simulatedDisclosure.
  ///
  /// In ta, this message translates to:
  /// **'மாதிரி — உண்மையான பணம் மாற்றப்படவில்லை'**
  String get simulatedDisclosure;

  /// No description provided for @sandboxBadge.
  ///
  /// In ta, this message translates to:
  /// **'மாதிரி (Sandbox)'**
  String get sandboxBadge;

  /// No description provided for @roadmapBanner.
  ///
  /// In ta, this message translates to:
  /// **'வருகிறது — இந்த முன்மாதிரியில் இல்லை'**
  String get roadmapBanner;

  /// No description provided for @pinCountProgress.
  ///
  /// In ta, this message translates to:
  /// **'{count} / {total}'**
  String pinCountProgress(int count, int total);

  /// No description provided for @roleMember.
  ///
  /// In ta, this message translates to:
  /// **'உறுப்பினர்'**
  String get roleMember;

  /// No description provided for @roleLeader.
  ///
  /// In ta, this message translates to:
  /// **'தலைவி'**
  String get roleLeader;

  /// No description provided for @roleApprover.
  ///
  /// In ta, this message translates to:
  /// **'இரண்டாம் ஒப்பந்ததாரர்'**
  String get roleApprover;

  /// No description provided for @roleOperator.
  ///
  /// In ta, this message translates to:
  /// **'உதவியாளர்'**
  String get roleOperator;

  /// No description provided for @exitPrompt.
  ///
  /// In ta, this message translates to:
  /// **'வெளியேற வேண்டுமா?'**
  String get exitPrompt;

  /// No description provided for @settingsTitle.
  ///
  /// In ta, this message translates to:
  /// **'அமைப்புகள் & ஒத்திசைவு'**
  String get settingsTitle;

  /// No description provided for @helpTitle.
  ///
  /// In ta, this message translates to:
  /// **'உதவி'**
  String get helpTitle;

  /// No description provided for @quorumTitle.
  ///
  /// In ta, this message translates to:
  /// **'குழு ஒப்புதல் பட்டியல்'**
  String get quorumTitle;

  /// No description provided for @s01Continue.
  ///
  /// In ta, this message translates to:
  /// **'தொடர்க'**
  String get s01Continue;

  /// No description provided for @s02Title.
  ///
  /// In ta, this message translates to:
  /// **'குழுவில் சேரவும் அல்லது உருவாக்கவும்'**
  String get s02Title;

  /// No description provided for @s02JoinCardTitle.
  ///
  /// In ta, this message translates to:
  /// **'என் குழுவில் சேர (QR / 6 இலக்கக் குறியீடு)'**
  String get s02JoinCardTitle;

  /// No description provided for @s02JoinCardSubtitle.
  ///
  /// In ta, this message translates to:
  /// **'இணையம் இல்லாவிட்டாலும் தலைவியின் QR மூலம் சேரலாம்'**
  String get s02JoinCardSubtitle;

  /// No description provided for @s02CreateCardTitle.
  ///
  /// In ta, this message translates to:
  /// **'புதிய குழு தொடங்க (தலைவி)'**
  String get s02CreateCardTitle;

  /// No description provided for @s02CreateCardSubtitle.
  ///
  /// In ta, this message translates to:
  /// **'புதிய சுயஉதவிக் குழுவைத் தொடங்கவும்'**
  String get s02CreateCardSubtitle;

  /// No description provided for @s02GroupCodeLabel.
  ///
  /// In ta, this message translates to:
  /// **'6 இலக்கக் குழு குறியீடு'**
  String get s02GroupCodeLabel;

  /// No description provided for @s02QrPayloadLabel.
  ///
  /// In ta, this message translates to:
  /// **'தலைவி QR தொகுப்பு'**
  String get s02QrPayloadLabel;

  /// No description provided for @s02ScanOfflineQr.
  ///
  /// In ta, this message translates to:
  /// **'ஆஃப்லைன் QR ஸ்கேன்'**
  String get s02ScanOfflineQr;

  /// No description provided for @s02JoinGroupButton.
  ///
  /// In ta, this message translates to:
  /// **'குழுவில் சேரவும்'**
  String get s02JoinGroupButton;

  /// No description provided for @s02GroupNameLabel.
  ///
  /// In ta, this message translates to:
  /// **'குழு பெயர்'**
  String get s02GroupNameLabel;

  /// No description provided for @s02VillageLabel.
  ///
  /// In ta, this message translates to:
  /// **'கிராமம்'**
  String get s02VillageLabel;

  /// No description provided for @s02OtpBanner.
  ///
  /// In ta, this message translates to:
  /// **'மாதிரி OTP குறியீடு: 123456'**
  String get s02OtpBanner;

  /// No description provided for @s02CreateGroupButton.
  ///
  /// In ta, this message translates to:
  /// **'குழு உருவாக்கவும்'**
  String get s02CreateGroupButton;

  /// No description provided for @s03Title.
  ///
  /// In ta, this message translates to:
  /// **'இந்த போனில் சுயவிவரம் சேர்க்க'**
  String get s03Title;

  /// No description provided for @s03NameLabel.
  ///
  /// In ta, this message translates to:
  /// **'பெயர்'**
  String get s03NameLabel;

  /// No description provided for @s03SpeakNameHint.
  ///
  /// In ta, this message translates to:
  /// **'பெயரைச் சொல்லவும்'**
  String get s03SpeakNameHint;

  /// No description provided for @s03RecordNameOptional.
  ///
  /// In ta, this message translates to:
  /// **'உங்கள் பெயரைப் பதிவு செய்ய (விருப்பம்)'**
  String get s03RecordNameOptional;

  /// No description provided for @s03SelectRole.
  ///
  /// In ta, this message translates to:
  /// **'பங்கு'**
  String get s03SelectRole;

  /// No description provided for @s03EnterPinFirst.
  ///
  /// In ta, this message translates to:
  /// **'4 இலக்க PIN அமைக்கவும்'**
  String get s03EnterPinFirst;

  /// No description provided for @s03EnterPinConfirm.
  ///
  /// In ta, this message translates to:
  /// **'PIN மீண்டும் உள்ளிடவும்'**
  String get s03EnterPinConfirm;

  /// No description provided for @s03PinMismatch.
  ///
  /// In ta, this message translates to:
  /// **'இரண்டு PIN-களும் பொருந்தவில்லை'**
  String get s03PinMismatch;

  /// No description provided for @s03SaveProfile.
  ///
  /// In ta, this message translates to:
  /// **'சுயவிவரம் சேமி'**
  String get s03SaveProfile;

  /// No description provided for @s04Title.
  ///
  /// In ta, this message translates to:
  /// **'குரல் & தரவு சம்மதம்'**
  String get s04Title;

  /// No description provided for @s04ListeningNotice.
  ///
  /// In ta, this message translates to:
  /// **'முழு விளக்கத்தையும் கேட்ட பிறகே பொத்தான்கள் இயங்கும்.'**
  String get s04ListeningNotice;

  /// No description provided for @s04ReplayAudio.
  ///
  /// In ta, this message translates to:
  /// **'மீண்டும் கேட்க'**
  String get s04ReplayAudio;

  /// No description provided for @s04CloudAiCheckbox.
  ///
  /// In ta, this message translates to:
  /// **'இணையம் இருக்கும்போது ஆன்லைன் AI (Sarvam / Groq / Lyzr) பயன்படுத்தவும்'**
  String get s04CloudAiCheckbox;

  /// No description provided for @s04DeclineButton.
  ///
  /// In ta, this message translates to:
  /// **'✗ வேண்டாம்'**
  String get s04DeclineButton;

  /// No description provided for @s04AgreeButton.
  ///
  /// In ta, this message translates to:
  /// **'✓ ஆம், சம்மதிக்கிறேன்'**
  String get s04AgreeButton;

  /// No description provided for @s04SayYesHint.
  ///
  /// In ta, this message translates to:
  /// **'அல்லது ஒலிக்குப் பிறகு \"ஆம்\" என்று சொல்லவும்'**
  String get s04SayYesHint;

  /// No description provided for @s05Title.
  ///
  /// In ta, this message translates to:
  /// **'குரல் தொகுப்பு பதிவிறக்கம்'**
  String get s05Title;

  /// No description provided for @s05WifiOnly.
  ///
  /// In ta, this message translates to:
  /// **'Wi-Fi வழியாக மட்டுமே பதிவிறக்கவும்'**
  String get s05WifiOnly;

  /// No description provided for @s05DownloadPack.
  ///
  /// In ta, this message translates to:
  /// **'தொகுப்பைப் பதிவிறக்கவும்'**
  String get s05DownloadPack;

  /// No description provided for @s05SideLoadPack.
  ///
  /// In ta, this message translates to:
  /// **'SD / USB வழியாக ஏற்று (JanAI Café)'**
  String get s05SideLoadPack;

  /// No description provided for @s05SkipVoice.
  ///
  /// In ta, this message translates to:
  /// **'இப்போதைக்கு குரல் இல்லாமல் பயன்படுத்தவும்'**
  String get s05SkipVoice;

  /// No description provided for @s06Title.
  ///
  /// In ta, this message translates to:
  /// **'மைக் & குரல் சோதனை'**
  String get s06Title;

  /// No description provided for @s06SayVanakkam.
  ///
  /// In ta, this message translates to:
  /// **'\"வணக்கம்\" என்று சொல்லுங்கள்'**
  String get s06SayVanakkam;

  /// No description provided for @s06TryAgainTip.
  ///
  /// In ta, this message translates to:
  /// **'இரண்டு முறை தோல்வி: அமைதியான இடத்தில் அருகில் பேசவும் அல்லது கீழே தட்டச்சு பயன்படுத்தவும்.'**
  String get s06TryAgainTip;

  /// No description provided for @s06UseKeypadFallback.
  ///
  /// In ta, this message translates to:
  /// **'விசைப்பலகை முறையில் தொடர்க'**
  String get s06UseKeypadFallback;

  /// No description provided for @s07SyncNow.
  ///
  /// In ta, this message translates to:
  /// **'இப்போது ஒத்திசை'**
  String get s07SyncNow;

  /// No description provided for @s07SpeechSpeed.
  ///
  /// In ta, this message translates to:
  /// **'படிக்கும் வேகம்'**
  String get s07SpeechSpeed;

  /// No description provided for @s07SpeedSlow.
  ///
  /// In ta, this message translates to:
  /// **'மெதுவாக'**
  String get s07SpeedSlow;

  /// No description provided for @s07SpeedNormal.
  ///
  /// In ta, this message translates to:
  /// **'இயல்பு'**
  String get s07SpeedNormal;

  /// No description provided for @s07TextSize.
  ///
  /// In ta, this message translates to:
  /// **'எழுத்து அளவு'**
  String get s07TextSize;

  /// No description provided for @s07CloudAiToggle.
  ///
  /// In ta, this message translates to:
  /// **'ஆன்லைன் AI சம்மதம் (Sarvam, Groq & Lyzr)'**
  String get s07CloudAiToggle;

  /// No description provided for @s07ChangePin.
  ///
  /// In ta, this message translates to:
  /// **'PIN மாற்றவும்'**
  String get s07ChangePin;

  /// No description provided for @s07GrievanceContact.
  ///
  /// In ta, this message translates to:
  /// **'குறை தீர்ப்பு: support@kuralvi.in (மாதிரி)'**
  String get s07GrievanceContact;

  /// No description provided for @s08ClipReport.
  ///
  /// In ta, this message translates to:
  /// **'வேலை பதிவு செய்வது எப்படி? (20 விநாடி)'**
  String get s08ClipReport;

  /// No description provided for @s08ClipEarnings.
  ///
  /// In ta, this message translates to:
  /// **'சம்பளம் பார்ப்பது எப்படி? (20 விநாடி)'**
  String get s08ClipEarnings;

  /// No description provided for @s08ClipDispute.
  ///
  /// In ta, this message translates to:
  /// **'சந்தேகம் கேட்பது எப்படி? (20 விநாடி)'**
  String get s08ClipDispute;

  /// No description provided for @s08ContactLeader.
  ///
  /// In ta, this message translates to:
  /// **'தலைவியை அழைக்க'**
  String get s08ContactLeader;

  /// No description provided for @m01Title.
  ///
  /// In ta, this message translates to:
  /// **'யார் பயன்படுத்துகிறீர்கள்?'**
  String get m01Title;

  /// No description provided for @m01AddProfile.
  ///
  /// In ta, this message translates to:
  /// **'சேர்'**
  String get m01AddProfile;

  /// No description provided for @m01PinLocked.
  ///
  /// In ta, this message translates to:
  /// **'தவறான முயற்சி அதிகம். {seconds} விநாடி காத்திருக்கவும்.'**
  String m01PinLocked(int seconds);

  /// No description provided for @m03Greeting.
  ///
  /// In ta, this message translates to:
  /// **'வணக்கம், {name}'**
  String m03Greeting(String name);

  /// No description provided for @m03MyWorkToday.
  ///
  /// In ta, this message translates to:
  /// **'இன்றைய வேலை'**
  String get m03MyWorkToday;

  /// No description provided for @m03EmptyWork.
  ///
  /// In ta, this message translates to:
  /// **'இன்னும் வேலை இல்லை. உங்கள் தலைவி அனுப்புவார்.'**
  String get m03EmptyWork;

  /// No description provided for @m03SeeAllOrders.
  ///
  /// In ta, this message translates to:
  /// **'அனைத்தும் பார்க்க'**
  String get m03SeeAllOrders;

  /// No description provided for @m03TodayTarget.
  ///
  /// In ta, this message translates to:
  /// **'இன்றைய இலக்கு: {count} பைகள்'**
  String m03TodayTarget(int count);

  /// No description provided for @m03AgreePayoutCard.
  ///
  /// In ta, this message translates to:
  /// **'பட்டுவாடா ஒப்புதல் தேவை'**
  String get m03AgreePayoutCard;

  /// No description provided for @m03TaskChangedCard.
  ///
  /// In ta, this message translates to:
  /// **'வேலை அளவு மாற்றப்பட்டுள்ளது'**
  String get m03TaskChangedCard;

  /// No description provided for @m03TileReport.
  ///
  /// In ta, this message translates to:
  /// **'வேலை பதிவு'**
  String get m03TileReport;

  /// No description provided for @m03TileEarnings.
  ///
  /// In ta, this message translates to:
  /// **'என் சம்பளம்'**
  String get m03TileEarnings;

  /// No description provided for @m03TileRecords.
  ///
  /// In ta, this message translates to:
  /// **'என் பதிவுகள்'**
  String get m03TileRecords;

  /// No description provided for @m03TileMessages.
  ///
  /// In ta, this message translates to:
  /// **'செய்திகள்'**
  String get m03TileMessages;

  /// No description provided for @m04Title.
  ///
  /// In ta, this message translates to:
  /// **'வேலை பதிவு செய்'**
  String get m04Title;

  /// No description provided for @m04TabVoice.
  ///
  /// In ta, this message translates to:
  /// **'குரல்'**
  String get m04TabVoice;

  /// No description provided for @m04TabType.
  ///
  /// In ta, this message translates to:
  /// **'தட்டச்சு'**
  String get m04TabType;

  /// No description provided for @m04SpeakPrompt.
  ///
  /// In ta, this message translates to:
  /// **'பணியைப் பற்றி சொல்லுங்கள்'**
  String get m04SpeakPrompt;

  /// No description provided for @m04SaveProgress.
  ///
  /// In ta, this message translates to:
  /// **'✓ பதிவைச் சேமி'**
  String get m04SaveProgress;

  /// No description provided for @m04Change.
  ///
  /// In ta, this message translates to:
  /// **'✗ மாற்று'**
  String get m04Change;

  /// No description provided for @m04DateToday.
  ///
  /// In ta, this message translates to:
  /// **'இன்று'**
  String get m04DateToday;

  /// No description provided for @m04DateYesterday.
  ///
  /// In ta, this message translates to:
  /// **'நேற்று'**
  String get m04DateYesterday;

  /// No description provided for @m04OverRemainingTitle.
  ///
  /// In ta, this message translates to:
  /// **'உங்களுக்கு இன்னும் {remaining} மட்டுமே மீதமுள்ளது. {suggested} என மாற்றவா?'**
  String m04OverRemainingTitle(int remaining, int suggested);

  /// No description provided for @m04HistoryTitle.
  ///
  /// In ta, this message translates to:
  /// **'பதிவு வரலாறு'**
  String get m04HistoryTitle;

  /// No description provided for @m04CorrectThis.
  ///
  /// In ta, this message translates to:
  /// **'இதைத் திருத்து'**
  String get m04CorrectThis;

  /// No description provided for @m10Title.
  ///
  /// In ta, this message translates to:
  /// **'செய்திகள்'**
  String get m10Title;

  /// No description provided for @m10Unheard.
  ///
  /// In ta, this message translates to:
  /// **'கேட்காதது'**
  String get m10Unheard;

  /// No description provided for @m10Heard.
  ///
  /// In ta, this message translates to:
  /// **'கேட்கப்பட்டது'**
  String get m10Heard;

  /// No description provided for @m10Play.
  ///
  /// In ta, this message translates to:
  /// **'▶ கேட்க'**
  String get m10Play;

  /// No description provided for @m11Title.
  ///
  /// In ta, this message translates to:
  /// **'என் பதிவுகள்'**
  String get m11Title;

  /// No description provided for @m12Title.
  ///
  /// In ta, this message translates to:
  /// **'மேலும்'**
  String get m12Title;

  /// No description provided for @talkbackSyncStatus.
  ///
  /// In ta, this message translates to:
  /// **'ஒத்திசைவு நிலை: {state}'**
  String talkbackSyncStatus(String state);

  /// No description provided for @navAssist.
  ///
  /// In ta, this message translates to:
  /// **'உதவி பதிவு'**
  String get navAssist;

  /// No description provided for @navSync.
  ///
  /// In ta, this message translates to:
  /// **'ஒத்திசைவு'**
  String get navSync;

  /// No description provided for @l00Title.
  ///
  /// In ta, this message translates to:
  /// **'குழு அமைப்பு'**
  String get l00Title;

  /// No description provided for @l01Title.
  ///
  /// In ta, this message translates to:
  /// **'வணக்கம், {name}'**
  String l01Title(String name);

  /// No description provided for @l01NeedsYou.
  ///
  /// In ta, this message translates to:
  /// **'உங்கள் கவனம் தேவை'**
  String get l01NeedsYou;

  /// No description provided for @l01ActiveOrders.
  ///
  /// In ta, this message translates to:
  /// **'நடப்பு ஆர்டர்கள்'**
  String get l01ActiveOrders;

  /// No description provided for @l01GroupProgress.
  ///
  /// In ta, this message translates to:
  /// **'குழு முன்னேற்றம்'**
  String get l01GroupProgress;

  /// No description provided for @l01PendingPayouts.
  ///
  /// In ta, this message translates to:
  /// **'நிலுவை பட்டுவாடா'**
  String get l01PendingPayouts;

  /// No description provided for @l01MembersActive.
  ///
  /// In ta, this message translates to:
  /// **'செயல் உறுப்பினர்கள்'**
  String get l01MembersActive;

  /// No description provided for @l02Title.
  ///
  /// In ta, this message translates to:
  /// **'குரல் ஆர்டர் பதிவு'**
  String get l02Title;

  /// No description provided for @l02Prompt.
  ///
  /// In ta, this message translates to:
  /// **'செய்தலைப் பற்றி சொல்லுங்கள்'**
  String get l02Prompt;

  /// No description provided for @l02Example.
  ///
  /// In ta, this message translates to:
  /// **'உதாரணம்: 500 பைகள், 20 நாட்கள், ஒரு பை ₹100'**
  String get l02Example;

  /// No description provided for @l02Disambiguate.
  ///
  /// In ta, this message translates to:
  /// **'இது வாங்குபவர் விலையா, உறுப்பினர் கூலியா?'**
  String get l02Disambiguate;

  /// No description provided for @l02LowConfHint.
  ///
  /// In ta, this message translates to:
  /// **'சரியாகக் கேட்டேனா?'**
  String get l02LowConfHint;

  /// No description provided for @l03Title.
  ///
  /// In ta, this message translates to:
  /// **'புரிந்துகொண்ட ஆர்டர்'**
  String get l03Title;

  /// No description provided for @l04Title.
  ///
  /// In ta, this message translates to:
  /// **'சாத்தியம் மற்றும் செலவு'**
  String get l04Title;

  /// No description provided for @l05Title.
  ///
  /// In ta, this message translates to:
  /// **'பணி ஒதுக்கீடு'**
  String get l05Title;

  /// No description provided for @l06Title.
  ///
  /// In ta, this message translates to:
  /// **'ஆர்டர் விவரம்'**
  String get l06Title;

  /// No description provided for @l07Title.
  ///
  /// In ta, this message translates to:
  /// **'தாமதம் & மறு ஒதுக்கீடு'**
  String get l07Title;

  /// No description provided for @l10Title.
  ///
  /// In ta, this message translates to:
  /// **'குழு உறுப்பினர்கள்'**
  String get l10Title;

  /// No description provided for @l11Title.
  ///
  /// In ta, this message translates to:
  /// **'உறுப்பினர் விவரம்'**
  String get l11Title;

  /// No description provided for @l12Title.
  ///
  /// In ta, this message translates to:
  /// **'ஆர்டர்கள்'**
  String get l12Title;

  /// No description provided for @l13Title.
  ///
  /// In ta, this message translates to:
  /// **'உதவி பதிவு (Café)'**
  String get l13Title;

  /// No description provided for @l14Title.
  ///
  /// In ta, this message translates to:
  /// **'ஒத்திசைவு மையம்'**
  String get l14Title;

  /// No description provided for @l15Title.
  ///
  /// In ta, this message translates to:
  /// **'அறிவிப்புகள்'**
  String get l15Title;

  /// No description provided for @l16Title.
  ///
  /// In ta, this message translates to:
  /// **'மேலும்'**
  String get l16Title;

  /// No description provided for @l17Title.
  ///
  /// In ta, this message translates to:
  /// **'குழு விதிகள் & ஒப்புதலாளர்கள்'**
  String get l17Title;

  /// No description provided for @l18Title.
  ///
  /// In ta, this message translates to:
  /// **'செயல்பாட்டுப் பதிவு'**
  String get l18Title;

  /// No description provided for @offlineVoiceChip.
  ///
  /// In ta, this message translates to:
  /// **'இணையம் இல்லை — குரல் வசதி செயல்படும்'**
  String get offlineVoiceChip;
}

class _KuralviLocalizationsDelegate
    extends LocalizationsDelegate<KuralviLocalizations> {
  const _KuralviLocalizationsDelegate();

  @override
  Future<KuralviLocalizations> load(Locale locale) {
    return SynchronousFuture<KuralviLocalizations>(
      lookupKuralviLocalizations(locale),
    );
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ta'].contains(locale.languageCode);

  @override
  bool shouldReload(_KuralviLocalizationsDelegate old) => false;
}

KuralviLocalizations lookupKuralviLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return KuralviLocalizationsEn();
    case 'ta':
      return KuralviLocalizationsTa();
  }

  throw FlutterError(
    'KuralviLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
