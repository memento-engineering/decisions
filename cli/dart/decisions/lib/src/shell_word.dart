final _plainWord = RegExp(r'^[A-Za-z0-9_./@%+=:,-]+$');

/// [value] as one POSIX shell word.
String shellWord(String value) =>
    _plainWord.hasMatch(value) ? value : "'${value.replaceAll("'", r"'\''")}'";
