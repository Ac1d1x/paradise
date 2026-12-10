/// Rejects TikZ drawing commands before they reach the math renderer.
final _tikzRe = RegExp(
  r'\\begin\s*\{tikz(?:picture)?\}|\\end\s*\{tikz(?:picture)?\}|\\begin\s*\{axis\}|'
  r'\\draw\b|\\filldraw\b|\\fill\b|\\node\b|\\path\b|\\coordinate\b|\\foreach\b|\\addplot\b',
);

bool looksLikeTikz(String s) => _tikzRe.hasMatch(s);
