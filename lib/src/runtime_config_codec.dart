import 'dart:convert';

import 'runtime_config_console.dart';

/// Parses the stable tab-delimited output contract. It does not validate
/// candidate values; all mutation decisions remain firmware-owned.
class RuntimeConfigCodec {
  static String quoteValue(String value) {
    if (value != '--persist' && !RegExp(r'[\s"\\]').hasMatch(value)) {
      return value;
    }
    return '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
  }

  static List<RuntimeConfigField> parseList(String output) {
    final lines = _lines(output);
    if (lines.isEmpty || lines.first != 'OK\tlist') {
      throw const FormatException('Expected OK<TAB>list');
    }
    final fields = <RuntimeConfigField>[];
    for (final line in lines.skip(1)) {
      final columns = line.split('\t');
      if (columns.length != 3 || columns[0].isEmpty || columns[1].isEmpty) {
        throw const FormatException('Malformed config list metadata row');
      }
      final flags = columns[2].split(',');
      final access = flags.first;
      final unsupported = flags.contains('unsupported');
      if (!unsupported && access != 'writable' && access != 'readonly') {
        throw const FormatException('Unknown config access metadata');
      }
      fields.add(
        RuntimeConfigField(
          key: columns[0],
          type: columns[1],
          readOnly: access == 'readonly' || unsupported,
          sensitive: flags.skip(1).contains('sensitive'),
          unsupported: unsupported,
        ),
      );
    }
    return fields;
  }

  static RuntimeConfigResult parseResult(String output) {
    final lines = _lines(output);
    if (lines.isEmpty) {
      throw const FormatException('Empty config response');
    }
    final first = lines.first.split('\t');
    if (first.first == 'ERROR') {
      if (first.length != 4) {
        throw const FormatException('Malformed config error response');
      }
      final key = first[2];
      final message = decodeEscaped(first[3]);
      return RuntimeConfigResult(
        output: output,
        fieldErrors: key == '-' ? const {} : {key: message},
      );
    }
    if (first.first != 'OK') {
      throw const FormatException('Unknown config response prefix');
    }
    if (first.length >= 2 && first[1] == 'get') {
      if (first.length != 4) {
        throw const FormatException('Malformed config get response');
      }
      return RuntimeConfigResult(
        output: output,
        key: first[2],
        value: decodeEscaped(first[3]),
        fieldErrors: const {},
      );
    }
    return RuntimeConfigResult(output: output);
  }

  static String decodeEscaped(String value) {
    final bytes = <int>[];
    final runes = value.runes.toList(growable: false);
    for (var i = 0; i < runes.length; i++) {
      final rune = runes[i];
      if (rune != 0x5c) {
        bytes.addAll(utf8.encode(String.fromCharCode(rune)));
        continue;
      }
      if (++i >= runes.length) {
        throw const FormatException('Trailing escape in config output');
      }
      switch (runes[i]) {
        case 0x5c:
          bytes.add(0x5c);
        case 0x74:
          bytes.add(0x09);
        case 0x6e:
          bytes.add(0x0a);
        case 0x72:
          bytes.add(0x0d);
        case 0x78:
          if (i + 2 >= runes.length) {
            throw const FormatException('Short hex escape in config output');
          }
          final hex = String.fromCharCodes([runes[i + 1], runes[i + 2]]);
          final byte = int.tryParse(hex, radix: 16);
          if (byte == null) {
            throw const FormatException('Invalid hex escape in config output');
          }
          bytes.add(byte);
          i += 2;
        default:
          throw const FormatException('Unknown escape in config output');
      }
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('Escaped config value is not valid UTF-8');
    }
  }

  static List<String> _lines(String output) {
    final trimmed = output.endsWith('\n')
        ? output.substring(0, output.length - 1)
        : output;
    if (trimmed.isEmpty) return const [];
    return trimmed.split('\n');
  }
}
