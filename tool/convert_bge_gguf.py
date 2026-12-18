"""Convert the pinned BGE model with the BERT WordPiece preset required by llama.cpp."""

import argparse
import hashlib
import subprocess
import sys
from pathlib import Path

LLAMA_REVISION = "77ea610b2b9e84cc5b97ba6196b7066d0861f192"
MODEL_REVISION = "7999e1d3359715c523056ef9478215996d62a620"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("llama_dir", type=Path)
    parser.add_argument("model_dir", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    if not (args.llama_dir / ".git_archival.txt").exists() and LLAMA_REVISION not in str(args.llama_dir):
        raise ValueError(f"llama.cpp path must identify pinned revision {LLAMA_REVISION}")
    if not (args.model_dir / "config.json").is_file():
        raise ValueError(f"Model directory is missing pinned BAAI checkpoint {MODEL_REVISION}")

    converter = args.llama_dir / "convert_hf_to_gguf.py"
    base = args.llama_dir / "conversion/base.py"
    source = base.read_text(encoding="utf-8")
    anchor = "    def get_vocab_base_pre("
    start = source.index(anchor)
    body = source.index(":\n", start) + 2
    patch = ("        if tokenizer.__class__.__name__ in {\"BertTokenizer\", \"BertTokenizerFast\"}:\n"
             "            return \"bert\"\n")
    if patch.strip() not in source:
        source = source[:body] + patch + source[body:]
        base.write_text(source, encoding="utf-8")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, str(converter), str(args.model_dir),
                    "--outfile", str(args.output), "--outtype", "q8_0"], check=True)
    metadata = args.output.with_suffix(args.output.suffix + ".sha256")
    metadata.write_text(f"{sha256(args.output)}  {args.output.name}\n", encoding="ascii")
    print(f"llama.cpp {LLAMA_REVISION}\nBAAI revision {MODEL_REVISION}\nGGUF SHA-256 {sha256(args.output)}")


if __name__ == "__main__":
    main()
