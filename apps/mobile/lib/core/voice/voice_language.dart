/// Languages the app can listen to and speak.
enum VoiceLanguage {
  tamil('ta', 'தமிழ்'),
  hindi('hi', 'हिन्दी'),
  english('en', 'English'),
  malayalam('ml', 'മലയാളം'),
  kannada('kn', 'ಕನ್ನಡ'),
  telugu('te', 'తెలుగు');

  const VoiceLanguage(this.code, this.nativeName);

  final String code;
  final String nativeName;

  String get localeTag => '$code-IN';

  /// The on-device command rules read Tamil and English only.
  bool get hasCommandRules => this == tamil || this == english;

  static VoiceLanguage? tryFromCode(String? code) {
    for (final language in values) {
      if (language.code == code) return language;
    }
    return null;
  }

  /// `ml-IN` and `ml` both give Malayalam. Unknown tags fall back to Tamil.
  static VoiceLanguage fromLocaleTag(String tag) =>
      tryFromCode(tag.split('-').first.toLowerCase()) ?? tamil;
}
