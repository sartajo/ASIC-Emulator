#!/usr/bin/env python3
"""Assemble a V2 program to a padded hex listing and a 517-bit loader frame."""
import argparse
from pathlib import Path
import re

OPS = "HALT WAIT IN OUT DRIVE SET COUNT LOOP CMP JNE JMP DELAY REPORT".split()


def number(token, limit, low=0):
    value = int(token, 0)
    if not low <= value <= limit:
        raise ValueError(f"{token} outside {low}..{limit}")
    return value


def pin(token):
    if not re.fullmatch("P[0-7]", token):
        raise ValueError(f"invalid pin {token}")
    return int(token[1])


def encode(op, args, labels):
    if op not in OPS:
        raise ValueError(f"unknown opcode {op}")
    word = OPS.index(op) << 12
    if op in ("HALT", "REPORT"):
        if args:
            raise ValueError(f"{op} takes no operands")
        return word
    if op in ("WAIT", "DRIVE"):
        p, b = args
        if op == "DRIVE" and b == "Z":
            return word | pin(p)
        return word | pin(p) | (number(b, 1) << 3) | (16 if op == "DRIVE" else 0)
    arg, = args
    if op in ("IN", "OUT"):
        return word | pin(arg)
    if op in ("LOOP", "JNE", "JMP"):
        return word | (labels[arg] if arg in labels else number(arg, 31))
    return word | number(arg, 255, 1 if op in ("COUNT", "DELAY") else 0)


def assemble(source):
    labels, code, guard = {}, [], None
    for line_no, line in enumerate(source.splitlines(), 1):
        line = line.partition(";")[0].strip().upper()
        if ":" in line:
            label, line = line.split(":", 1)
            if not re.fullmatch("[A-Z_][A-Z_0-9]*", label) or label in labels:
                raise ValueError(f"invalid or duplicate label {label}")
            if len(code) >= 32:
                raise ValueError("label outside memory")
            labels[label] = len(code)
        if not line.strip():
            continue
        op, *args = line.replace(",", " ").split()
        if op == ".GUARD":
            if guard is not None:
                raise ValueError("duplicate guard")
            p, b = args
            guard = 16 | (number(b, 1) << 3) | pin(p)
        else:
            code.append((line_no, op, args))
    if not 1 <= len(code) <= 32:
        raise ValueError("expected 1..32 instructions")
    words = []
    for line_no, op, args in code:
        try:
            words.append(encode(op, args, labels))
        except ValueError as error:
            raise ValueError(f"line {line_no}: {error}") from error
    return guard or 0, words + [0] * (32 - len(words))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()
    try:
        config, image = assemble(args.source.read_text())
    except ValueError as error:
        parser.error(str(error))
    args.output_dir.mkdir(parents=True, exist_ok=True)
    base = args.output_dir / args.source.stem
    base.with_suffix(".hex").write_text("".join(f"{w:04X}\n" for w in image))
    frame = f"{config:05b}" + "".join(f"{w:016b}" for w in image)
    base.with_suffix(".bits").write_text(frame + "\n")
