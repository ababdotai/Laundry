"""Convert a pplx-decider v1.3 checkpoint (PyTorch, `Qwen3_5Model` + readout) to an MLX folder.

    python convert.py <src_checkpoint> <dst_dir> [--bits 4] [--group-size 64] [--mode affine]
                      [--keep in_proj_a,in_proj_b] [--dtype bfloat16] [--no-locate]

What it does:
- renames the backbone tensors to the `mlx_vlm.models.qwen3_5` layout and applies mlx-vlm's own `sanitize`
  (conv1d axis move, patch-embed transpose, +1 on the zero-centred RMSNorm weights);
- stores the decision readout (`readout.safetensors`, [255, hidden]) as `language_model.lm_head`, unquantized;
- quantizes the language backbone (`--bits 0` keeps everything in `--dtype`); the vision tower, the readout,
  norms, conv1d, `A_log` / `dt_bias` and any `--keep` suffixes are never quantized;
- copies the tokenizer, protocol configs, licence files and (unless `--no-locate`) `locate-span/` unchanged.

`decider_mlx.py` (written next to the weights by the caller) is the runtime; stock mlx-lm / mlx-vlm loaders run
causal attention with a vocabulary head and do not reproduce this model.
"""

from __future__ import annotations

import argparse
import json
import shutil
import time
from pathlib import Path

import mlx.core as mx
import mlx.nn as nn
from mlx.utils import tree_flatten
from mlx_vlm.models.qwen3_5 import Model, ModelConfig

MAX_OPTIONS = 255
SHARD_BYTES = 5 << 30
COPY = [
    "LICENSE", "NOTICE", "chat_template.jinja", "decision_config.json", "joint_config.json",
    "processor_config.json", "tokenizer.json", "tokenizer_config.json",
]
NORM_SUFFIXES = (
    ".input_layernorm.weight", ".post_attention_layernorm.weight", "model.norm.weight", ".q_norm.weight", ".k_norm.weight",
)


def build(config: dict) -> Model:
    model = Model(ModelConfig.from_dict(config))
    hidden = config["text_config"]["hidden_size"]
    model.language_model.lm_head = nn.Linear(hidden, MAX_OPTIONS, bias=False)  # the decision readout
    return model


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--bits", type=int, default=4, help="0 = no quantization")
    ap.add_argument("--group-size", type=int, default=64)
    ap.add_argument("--mode", default="affine")
    ap.add_argument("--keep", default="", help="comma-separated module-path suffixes to leave unquantized")
    ap.add_argument("--dtype", default="bfloat16", choices=["bfloat16", "float32"])
    ap.add_argument("--no-locate", action="store_true")
    args = ap.parse_args()

    src, dst = Path(args.src), Path(args.dst)
    dst.mkdir(parents=True, exist_ok=True)
    dtype = getattr(mx, args.dtype)
    keep = tuple(s for s in args.keep.split(",") if s)
    config = json.loads((src / "config.json").read_text())
    started = time.time()

    # ---- load (lazily), rename and sanitize ----------------------------------------------------------
    raw: dict[str, mx.array] = {}
    for shard in sorted(src.glob("model-*.safetensors")):
        raw.update(mx.load(str(shard)))
    if any(key.startswith(("lm_head", "mtp")) for key in raw):
        raise ValueError("Expected a bare Qwen3_5Model checkpoint (no lm_head / mtp tensors)")
    # Copies: mlx-vlm's sanitize shifts the norm weights in place (`value += 1.0`).
    originals = {key: mx.array(value) for key, value in raw.items()
                 if key.endswith(NORM_SUFFIXES) or "conv1d.weight" in key}
    model = build(config)
    weights = model.sanitize({f"model.{key}": value for key, value in raw.items()})
    weights = model.vision_tower.sanitize(weights)
    readout = mx.load(str(src / "readout.safetensors"))
    if list(readout) != ["weight"] or readout["weight"].shape != (MAX_OPTIONS, config["text_config"]["hidden_size"]):
        raise ValueError("Unexpected readout.safetensors layout")
    weights["language_model.lm_head.weight"] = readout["weight"]

    # Zero-centred RMSNorm weights: the reference computes (1 + w) in fp32. mlx-vlm's sanitize adds the 1 in
    # bf16, which rounds weights above 2 to 1/64. Store the exact fp32 sum instead (a few hundred small vectors);
    # decider_mlx.py runs these norms in fp32 and casts back, as the reference does.
    norm_keys = set()
    for key, value in originals.items():
        new_key = "language_model.model." + key.removeprefix("language_model.")
        new = weights[new_key]
        if "conv1d.weight" in key:
            assert new.shape == (value.shape[0], value.shape[2], value.shape[1]), (key, new.shape)
            continue
        exact = value.astype(mx.float32) + 1.0
        # sanitize must have applied the shift itself (within bf16 rounding); otherwise its detection changed.
        assert mx.abs(new.astype(mx.float32) - exact).max().item() <= 0.04, f"norm weight {key} was not shifted by +1"
        weights[new_key] = exact
        norm_keys.add(new_key)
    print(f"sanitized {len(weights)} tensors; {len(norm_keys)} RMSNorm weights stored as exact fp32 (1 + w)")

    def cast(key: str, value: mx.array) -> mx.array:
        if not mx.issubdtype(value.dtype, mx.floating) or key in norm_keys:
            return value
        return value.astype(dtype)

    weights = {key: cast(key, value) for key, value in weights.items()}
    model.load_weights(list(weights.items()), strict=True)

    # ---- quantize ------------------------------------------------------------------------------------
    quantized: list[str] = []
    skipped: list[str] = []
    if args.bits:
        def predicate(path: str, module: nn.Module) -> bool | dict:
            if not hasattr(module, "to_quantized"):
                return False
            if path.startswith("vision_tower") or path.endswith("lm_head") or path.endswith(keep or ("\0",)):
                skipped.append(path)
                return False
            if module.weight.shape[-1] % args.group_size:
                skipped.append(path)
                return False
            quantized.append(path)
            return {"bits": args.bits, "group_size": args.group_size, "mode": args.mode}

        nn.quantize(model, class_predicate=predicate)
        # The standard MLX layout: global settings, then `false` for the language-model modules left unquantized.
        config["quantization"] = {"group_size": args.group_size, "bits": args.bits, "mode": args.mode,
                                  **{path: False for path in sorted(skipped) if path.startswith("language_model")}}
        config["quantization_config"] = config["quantization"]
    else:
        config.pop("quantization", None)
        config.pop("quantization_config", None)

    # ---- save shards (evaluating one shard at a time) -------------------------------------------------
    for old in dst.glob("model*.safetensors*"):
        old.unlink()
    params = dict(tree_flatten(model.parameters()))
    shards: list[dict[str, mx.array]] = [{}]
    size = 0
    for key in sorted(params):
        nbytes = params[key].nbytes
        if size and size + nbytes > SHARD_BYTES:
            shards.append({})
            size = 0
        shards[-1][key] = params[key]
        size += nbytes
    index = {"metadata": {"format": "mlx", "total_size": sum(v.nbytes for v in params.values()),
                          "total_parameters": sum(v.size for v in params.values())}, "weight_map": {}}
    for number, shard in enumerate(shards, 1):
        name = f"model-{number:05d}-of-{len(shards):05d}.safetensors"
        mx.eval(*shard.values())
        mx.save_safetensors(str(dst / name), shard, metadata={"format": "mlx"})
        for key in shard:
            index["weight_map"][key] = name
        print(f"  {name}: {len(shard)} tensors, {sum(v.nbytes for v in shard.values()) / 1e9:.2f} GB", flush=True)
        for key in shard:  # release
            params[key] = None
        shard.clear()
        mx.clear_cache()
    (dst / "model.safetensors.index.json").write_text(json.dumps(index, indent=2))
    (dst / "config.json").write_text(json.dumps(config, indent=2))

    for name in COPY:
        shutil.copy2(src / name, dst / name)
    if not args.no_locate and (src / "locate-span").is_dir():
        shutil.copytree(src / "locate-span", dst / "locate-span", dirs_exist_ok=True)

    total = sum(f.stat().st_size for f in dst.glob("model-*.safetensors"))
    print(f"wrote {dst} in {time.time() - started:.0f}s: {total / 1e9:.2f} GB of backbone weights, "
          f"{len(quantized)} modules quantized, {len(skipped)} quantizable modules kept in {args.dtype}")


if __name__ == "__main__":
    main()
