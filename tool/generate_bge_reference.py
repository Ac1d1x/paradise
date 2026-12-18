"""Generate normalized CLS reference embeddings for the pinned BGE checkpoint."""

import argparse
import json
from pathlib import Path

import torch
from transformers import AutoModel, AutoTokenizer

SAMPLES = [
    "我喜欢喝无糖豆浆。",
    "我更偏好不加糖的豆浆",
    "繁體中文：我喜歡無糖豆漿。",
    "BASS Android embedding runtime",
    "Mi 6X with Android 15",
    "SQL、SQLite v3 与 GGUF Q8_0",
    "OpenAI API、RRF 和 BM25",
    "咖啡 ☕ 与旅行 ✈️",
    "大小写 CaseSensitive caseSensitive USER_ID userId",
    "这是一段超过模型最大 token 长度的输入。" * 100,
]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("model_dir", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    tokenizer = AutoTokenizer.from_pretrained(args.model_dir, do_lower_case=False)
    if tokenizer.do_lower_case:
        raise ValueError("Expected do_lower_case=false")
    model = AutoModel.from_pretrained(args.model_dir).eval()
    rows = []
    with torch.inference_mode():
        for text in SAMPLES:
            batch = tokenizer(text, return_tensors="pt", truncation=True, max_length=512)
            embedding = model(**batch).last_hidden_state[:, 0, :]
            embedding = torch.nn.functional.normalize(embedding, p=2, dim=1)[0]
            rows.append({"text": text, "tokens": batch["input_ids"][0].tolist(),
                         "vector": embedding.tolist()})
    args.output.write_text(json.dumps({"dimension": 512, "pooling": "CLS",
                                      "normalize": "L2", "do_lower_case": False,
                                      "samples": rows}, ensure_ascii=False, indent=2),
                           encoding="utf-8")


if __name__ == "__main__":
    main()
