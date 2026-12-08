class VerdictReason {
  const VerdictReason({required this.title, required this.detail});

  final String title;
  final String detail;

  factory VerdictReason.fromJson(Map<String, dynamic> json) {
    return VerdictReason(
      title: json["title"]?.toString() ?? "",
      detail: json["detail"]?.toString() ?? "",
    );
  }

  Map<String, dynamic> toJson() => {
        "title": title,
        "detail": detail,
      };
}

class AiVerdict {
  const AiVerdict({
    required this.title,
    required this.summary,
    required this.fitScore,
    required this.reasons,
    this.selectedParticipant,
    this.selectedOpinion,
    this.insufficient = false,
    this.localized = const {},
  });

  final String title;
  final String summary;
  final int fitScore;
  final List<VerdictReason> reasons;
  final int? selectedParticipant;
  final String? selectedOpinion;
  final bool insufficient;
  final Map<String, AiVerdict> localized;

  AiVerdict forLanguage(String code) => localized[code] ?? this;

  factory AiVerdict.fromJson(Map<String, dynamic> json) {
    final rawReasons = json["reasons"];
    final rawLocalized = json["localized"];
    final translations = <String, AiVerdict>{};
    if (rawLocalized is Map<String, dynamic>) {
      for (final code in ["ko", "en"]) {
        final translation = rawLocalized[code];
        if (translation is Map<String, dynamic>) {
          translations[code] = AiVerdict.fromJson({
            "title": translation["title"],
            "summary": translation["summary"],
            "reasons": translation["reasons"],
            "fitScore": json["fitScore"],
            "insufficient": json["insufficient"],
          });
        }
      }
    }
    return AiVerdict(
      insufficient: json["insufficient"] == true,
      localized: translations,
      selectedParticipant: (json["selectedParticipant"] as num?)?.toInt(),
      selectedOpinion: json["selectedOpinion"]?.toString(),
      title: json["title"]?.toString() ?? "",
      summary: json["summary"]?.toString() ?? "",
      fitScore:
          (json["fitScore"] as num?)?.round().clamp(0, 100).toInt() ?? 0,
      reasons: rawReasons is List
          ? rawReasons
              .whereType<Map<String, dynamic>>()
              .map(VerdictReason.fromJson)
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        "title": title,
        "summary": summary,
        "selectedParticipant": selectedParticipant,
        "selectedOpinion": selectedOpinion,
        "fitScore": fitScore,
        "insufficient": insufficient,
        if (localized.isNotEmpty)
          "localized": localized.map((code, verdict) => MapEntry(code, verdict.toJson())),
        "reasons": reasons.map((reason) => reason.toJson()).toList(),
      };
}
