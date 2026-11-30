"""Optional GitHub transport pieces. The app verifies the reassembled parent against its signed manifest."""
import argparse
from pathlib import Path

BLOCK = 8 * 1024 * 1024
if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('output', type=Path)
    parser.add_argument('assets', type=Path, nargs='+')
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    for source in args.assets:
        if source.stat().st_size <= BLOCK:
            continue
        with source.open('rb') as stream:
            index = 0
            while block := stream.read(BLOCK):
                (args.output/f'{source.name}.p{index:03d}').write_bytes(block)
                index += 1
