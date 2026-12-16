
import argparse


def convert_to_lsb_binary(input_file, output_file, encoding="utf-8"):
    """
    Reads a text file, encodes it into bytes, and writes each byte
    as 8 bits, LSB first.

    Example:
        ASCII 'A' = 0x41 = 01000001 (MSB first)
        LSB first = 10000010
    """

    with open(input_file, "r", encoding=encoding) as f:
        content = f.read()

    # Convert text into bytes
    data = content.encode(encoding)

    # Convert every byte to LSB-first binary
    binary_data = ""

    for byte in data:
        bits = format(byte, "08b")
        binary_data += bits[::-1]

    # Write binary representation to output file
    with open(output_file, "w") as f:
        f.write(binary_data)

    print(f"Input file:  {input_file}")
    print(f"Output file: {output_file}")
    print(f"Number of bytes: {len(data)}")
    print(f"Number of bits: {len(binary_data)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Convert text file to LSB-first binary."
    )

    parser.add_argument("input", help="Input text file")
    parser.add_argument("output", help="Output binary text file")
    parser.add_argument(
        "--encoding",
        default="utf-8",
        help="Text encoding (default: utf-8)"
    )

    args = parser.parse_args()

    convert_to_lsb_binary(args.input, args.output, args.encoding)
