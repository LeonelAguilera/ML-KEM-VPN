
import argparse


def hex_to_lsb_binary(input_file, output_file):
    """
    Reads a hexadecimal SHA3 output and converts it to binary,
    with each byte represented LSB first.

    Example:
        Hex:          A3
        Normal binary: 10100011
        LSB first:     11000101
    """

    with open(input_file, "r") as f:
        hex_data = f.read().strip()

    # Remove optional 0x prefix and whitespace
    hex_data = hex_data.replace("0x", "").replace("0X", "")
    hex_data = "".join(hex_data.split())

    # Validate hexadecimal input
    try:
        bytes_data = bytes.fromhex(hex_data)
    except ValueError:
        raise ValueError("Input file contains invalid hexadecimal data.")

    # Convert each byte to LSB-first binary
    binary_data = ""

    for byte in bytes_data:
        bits = format(byte, "08b")
        binary_data += bits[::-1]

    # Write output
    with open(output_file, "w") as f:
        f.write(binary_data)

    print(f"Input file:  {input_file}")
    print(f"Output file: {output_file}")
    print(f"Number of bytes: {len(bytes_data)}")
    print(f"Number of bits: {len(binary_data)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Convert SHA3 hexadecimal output to LSB-first binary."
    )

    parser.add_argument("input", help="Input hexadecimal file")
    parser.add_argument("output", help="Output binary file")

    args = parser.parse_args()

    hex_to_lsb_binary(args.input, args.output)
