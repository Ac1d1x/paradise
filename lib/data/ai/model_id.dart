// gateways hand out model ids that exist in no catalog
// the vendor token and the version number are the only signal available

const _vendorVision = {'claude', 'gemini', 'grok'};

final _visionRe = RegExp(
  r'\b(gpt-4o|gpt-4-1\b|gpt-4-turbo|gpt-5|o1|o3|o4|llama-3-[89]\b|llama-4|llava|qwen-vl|qwen2-5-vl|qwen3-vl|deepseek-v4|step-1v|kimi-vl|glm-4v|mistral-small|nova-(lite|pro|premier)|command-r|phi-[34]|aya|gemma-3|internlm|ernie-4-5\b|hunyuan-vision|minicpm-v|internvl|pixtral)',
);

final _reasoningRe = RegExp(
  r'\b(thinking|reasoner|reasoning|r1|r2|qwq|deepseek-r|o1|o3|o4|gpt-5|gpt-oss|kimi-k2|kimi-k3|max-thinking|seed-thinking|hunyuan-a13b)',
);

final _t2iRe = RegExp(r'\b(t2i|image-gen|text-to-image|dall-e|imagen|flux|sdxl|stable-diffusion|kolors|qwen-image|seedream|wanx|hidream|ernie-image)');

// extended thinking is the default from these versions onward
const _thinkingFloor = {'claude': (3, 7), 'gemini': (2, 5)};

String normalizeModelId(String id) => id.trim().toLowerCase().replaceAll(RegExp(r'[-_.]+'), '-');

final _versionNumber = RegExp(r'^\d{1,7}$');

// The capability floor uses major/minor only, not the patch or dated suffix.
(int, int) _generationOf(List<String> tokens) {
  final majorIndex = tokens.indexWhere(_versionNumber.hasMatch);
  if (majorIndex < 0) return (0, 0);
  final minorIndex = majorIndex + 1;
  final minor = minorIndex < tokens.length && _versionNumber.hasMatch(tokens[minorIndex]) ? int.parse(tokens[minorIndex]) : 0;
  return (int.parse(tokens[majorIndex]), minor);
}

class IdGuess {
  const IdGuess({this.vision, this.reasoning, this.textToImage, this.video});
  final bool? vision;
  final bool? reasoning;
  final bool? textToImage;
  final bool? video;

  IdGuess merge(IdGuess other) => IdGuess(
        vision: vision == true || other.vision == true,
        reasoning: reasoning == true || other.reasoning == true,
        textToImage: textToImage == true || other.textToImage == true,
        video: video == true || other.video == true,
      );
}

IdGuess guessFromModelId(String id) {
  final n = normalizeModelId(id);
  final tokens = n.split('-');
  final family = tokens.isEmpty ? '' : tokens.first;
  var vision = false;
  var reasoning = _reasoningRe.hasMatch(n);
  var t2i = false;
  if (_visionRe.hasMatch(n) || _vendorVision.contains(family)) vision = true;
  final floor = _thinkingFloor[family];
  if (!reasoning && floor != null) {
    final (major, minor) = _generationOf(tokens);
    final (floorMajor, floorMinor) = floor;
    reasoning = major > floorMajor || (major == floorMajor && minor >= floorMinor);
  }
  if (_t2iRe.hasMatch(n)) t2i = true;
  // gemini is the one family that reliably takes native video input; its
  // image-generation variants are the exception, so require vision too
  var video = family == 'gemini' && vision && !n.contains('image');
  // qwen vl/omni generations understand video, and deepseek v4.1 takes
  // native video input; the id arrives normalized (dashes, lowercased)
  final videoRe = RegExp(r'qwen(-vl|2-5-vl|3-vl|3-omni)|deepseek-v4(-1|p1)\b');
  if (videoRe.hasMatch(n)) video = true;
  return IdGuess(vision: vision, reasoning: reasoning, textToImage: t2i, video: video);
}
