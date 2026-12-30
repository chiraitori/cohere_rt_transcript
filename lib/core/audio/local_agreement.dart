/// Result of feeding one hypothesis pass into [LocalAgreementTracker].
class AgreementUpdate {
  const AgreementUpdate({
    required this.committed,
    required this.partial,
  });

  /// Stable words confirmed across consecutive hypotheses (append-only).
  final String committed;

  /// Trailing words that may still change as more audio arrives.
  final String partial;

  String get combined {
    if (committed.isEmpty) return partial;
    if (partial.isEmpty) return committed;
    return '$committed $partial';
  }
}

/// Implements LocalAgreement-2 word stabilization (as in whisper_streaming and
/// ctstream): words that agree across two consecutive partial decodes of the
/// same utterance are promoted to [committed], while the unstable suffix stays
/// in [partial].
///
/// For non-space-delimited scripts (Chinese, Japanese), tokens stay in
/// [partial] until the utterance endpoint finalizes them.
class LocalAgreementTracker {
  List<String> _prevWords = const [];
  List<String> _committedWords = const [];
  int _activeUtteranceIndex = -1;

  static final RegExp _stripPunct = RegExp(r'''[.,!?;:"'“”‘’()\[\]{}…—–]''');

  AgreementUpdate updatePartial({
    required int utteranceIndex,
    required String hypothesis,
    bool isSpaceDelimited = true,
  }) {
    if (utteranceIndex != _activeUtteranceIndex) {
      reset(utteranceIndex: utteranceIndex);
    }

    final clean = hypothesis.trim();
    if (clean.isEmpty) {
      return AgreementUpdate(
        committed: _committedWords.join(' '),
        partial: '',
      );
    }

    if (!isSpaceDelimited) {
      return AgreementUpdate(committed: '', partial: clean);
    }

    final words = clean.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

    // Compute longest common prefix between previous and current hypothesis.
    final minLen =
        words.length < _prevWords.length ? words.length : _prevWords.length;
    var commonPrefix = 0;
    while (commonPrefix < minLen &&
        _normalize(_prevWords[commonPrefix]) == _normalize(words[commonPrefix])) {
      commonPrefix++;
    }

    // Never shrink already committed text inside this utterance.
    if (commonPrefix > _committedWords.length) {
      _committedWords = List<String>.from(words.sublist(0, commonPrefix));
    }

    _prevWords = words;

    final partialStart = _committedWords.length <= words.length
        ? _committedWords.length
        : words.length;
    final partialWords = words.sublist(partialStart);

    return AgreementUpdate(
      committed: _committedWords.join(' '),
      partial: partialWords.join(' '),
    );
  }

  /// Finalizes the active utterance and resets internal state for the next one.
  String finalize({
    required int utteranceIndex,
    required String hypothesis,
  }) {
    final clean = hypothesis.trim();
    reset(utteranceIndex: utteranceIndex + 1);
    return clean;
  }

  void reset({int utteranceIndex = -1}) {
    _activeUtteranceIndex = utteranceIndex;
    _prevWords = const [];
    _committedWords = const [];
  }

  static String _normalize(String word) {
    return word.toLowerCase().replaceAll(_stripPunct, '').trim();
  }
}
