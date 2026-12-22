import 'dart:convert';
import 'dart:typed_data';

/// 保留诊断正文的结构与长度，只替换凭据和个人信息，不裁剪正常内容。
class DiagnosticRedactor {
  DiagnosticRedactor._();

  static const secret = '[REDACTED_SECRET]';
  static const personal = '[REDACTED_PERSONAL]';

  // 单遍字符特征位，用于严格数学等价的子阶段门控（绝不跳过任何可能匹配的规则）。
  static const int _flagQuote = 1 << 0; // "
  static const int _flagAsciiColon = 1 << 1; // :
  static const int _flagFullColon = 1 << 2; // ：
  static const int _flagEquals = 1 << 3; // =
  static const int _flagLt = 1 << 4; // <
  static const int _flagPercent = 1 << 5; // %
  static const int _flagAt = 1 << 6; // @
  static const int _flagSlash = 1 << 7; // /
  static const int _flagDash = 1 << 8; // -
  static const int _flagDot = 1 << 9; // .
  static const int _flagSpace = 1 << 10; // ASCII/常见空白
  static const int _flagDigitRun11 = 1 << 11; // 连续 >= 11 位 ASCII 数字

  static const _secretKeys = {
    'authorization',
    'proxyauthorization',
    'cookie',
    'setcookie',
    'castgc',
    'jsessionid',
    'enssessionid',
    'password',
    'passwd',
    'pwd',
    'pin',
    'ticket',
    'token',
    'accesstoken',
    'refreshtoken',
    'idtoken',
    'synjonesauth',
    'secret',
    'clientsecret',
    'privatekey',
    'privatekeypem',
    'privatekeypkcs8pem',
    'publickeycredential',
    'signature',
    'assertion',
    'attestationobject',
    'authenticatordata',
    'clientdatajson',
    'credentialid',
    'credential',
    'passkey',
    'rawid',
    'anonbiometricsd',
    'execution',
    'csrf',
    'xsrf',
    'ssaid',
    'machineguid',
    'deviceid',
    'androidid',
    'xclientid',
    'xdeviceid',
    'xclientdeviceid',
  };
  static const _personalKeys = {
    'studentid',
    'studentno',
    'studentnumber',
    'username',
    'account',
    'userid',
    'name',
    'realname',
    'fullname',
    'studentname',
    'teachername',
    'coursename',
    'course',
    'score',
    'grade',
    'gpa',
    'room',
    'roomid',
    'roomno',
    'roomnumber',
    'dorm',
    'dormitory',
    'phone',
    'mobile',
    'email',
    'address',
    'idcard',
    'identitynumber',
    'latitude',
    'longitude',
    'lat',
    'lng',
    'lon',
    'location',
    'query',
    'keyword',
    'search',
    'searchword',
    'searchtext',
    'xh',
    'xm',
    'xsxm',
    'xsmc',
    'jsxm',
    'jsmc',
    'kcmc',
    'cj',
    'zcj',
    'pscj',
    'kscj',
    'jxcj',
    'sfzh',
    'zjh',
    'sjhm',
    'lxdh',
    '学号',
    '姓名',
    '学生姓名',
    '教师姓名',
    '课程名称',
    '课程名',
    '成绩',
    '总评成绩',
    '平时成绩',
    '考试成绩',
    '绩点',
    '宿舍',
    '宿舍号',
    '房间',
    '房间号',
    '手机号',
    '联系电话',
    '身份证号',
    '搜索词',
    '地址',
  };

  static final _urlPattern = RegExp(
    r'''https?://[^\s<>"']+''',
    caseSensitive: false,
  );
  static final _urlUserInfoPattern = RegExp(r'(?<=://)[^/@]+@');
  static final _urlQueryParamPattern = RegExp(r'([?&#])([^=?&#/]+)=([^&#]*)');
  static final _pemPrivateKeyPattern = RegExp(
    r'-----BEGIN [^-]*PRIVATE KEY-----.*?-----END [^-]*PRIVATE KEY-----',
    caseSensitive: false,
    dotAll: true,
  );
  static final _jwtPattern = RegExp(
    r'\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b',
  );
  static final _headerLinePattern = RegExp(
    r'(?<=^|\n)[ \t]*(?:(?:proxy-)?authorization|(?:set-)?cookie)\s*[:=][^\r\n]*',
    caseSensitive: false,
  );
  static final _headerSplitPattern = RegExp(r'[:=]');
  static final _bearerBasicPattern = RegExp(
    r'\b(?:bearer|basic)\s+[A-Za-z0-9+/=_\-.]+',
    caseSensitive: false,
  );
  static final _studentIdPattern = RegExp(r'(?<!\d)\d{12}(?!\d)');
  static final _phonePattern = RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)');
  static final _idCardPattern = RegExp(r'(?<!\d)\d{17}[\dXx](?![\dA-Za-z])');
  static final _emailPattern = RegExp(
    r'(?<![A-Za-z0-9.!#$%&*+/=?^_`{|}~-])[A-Za-z0-9.!#$%&*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}',
  );

  static final _assignmentDelimiterPattern = RegExp(
    r'''[\s&;,，；。！？<>"'\[\]{}]''',
  );
  static final _htmlTagPattern = RegExp(r'<[^>]*>');
  static final _multipartHeaderCheckPattern = RegExp(
    r'content-disposition:',
    caseSensitive: false,
  );
  static final _multipartHeaderLinePattern = RegExp(
    r'^[ \t]*Content-Disposition:[^\r\n]*',
    multiLine: true,
    caseSensitive: false,
  );
  static final _assignmentKeyPattern = RegExp(
    r'(?<![\w\-㐀-鿿])([\w\-㐀-鿿]+)\s*[=:：]\s*',
  );
  static final _jsonKeyPattern = RegExp(r'"((?:[^"\\]|\\.)*)"\s*:\s*');
  static final _encodedParamPattern = RegExp(
    r'([?&;]|^)([^=\s&;]+)=([^&\s;]*)',
  );
  static final _multipartBlockPattern = RegExp(
    r'(^|\r?\n)(Content-Disposition:[^\r\n]*(?:\r?\n(?!\r?\n)[^\r\n]*)*\r?\n\r?\n)(.*?)(?=\r?\n--|$)',
    caseSensitive: false,
    dotAll: true,
  );
  static final _htmlAttributes = RegExp(
    r'''([^\s=<>"']+)(\s*=\s*)(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    caseSensitive: false,
  );
  static final _htmlNumericEntityPattern = RegExp(
    r'&#(?:x([0-9a-f]+)|(\d+));',
    caseSensitive: false,
  );
  static final _htmlOpenTagPattern = RegExp(
    r'<[a-z][^>]*>',
    caseSensitive: false,
  );
  static final _htmlControlTagPattern = RegExp(
    r'^<(?:input|meta)\b',
    caseSensitive: false,
  );
  static final _dataAttrPrefixPattern = RegExp(r'^data-');
  static final _htmlTextareaPattern = RegExp(
    r'(<textarea\b[^>]*>)(.*?)(</textarea\s*>)',
    caseSensitive: false,
    dotAll: true,
  );
  static final _htmlTablePattern = RegExp(
    r'<table\b[^>]*>.*?</table\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  static final _htmlRowPattern = RegExp(
    r'<tr\b[^>]*>.*?</tr\s*>',
    caseSensitive: false,
    dotAll: true,
  );
  static final _htmlCellPattern = RegExp(
    r'(<t[dh]\b[^>]*>)(.*?)(</t[dh]\s*>)',
    caseSensitive: false,
    dotAll: true,
  );
  static final _trailingColonPattern = RegExp(r'[:：]$');
  static final _credentialRawIdPattern = RegExp(r'"rawId"\s*:');
  static final _credentialPublicKeyPattern = RegExp(
    r'"type"\s*:\s*"public-key"',
  );

  static const _ordinaryHeadings = {
    '状态',
    '序号',
    '编号',
    '类别',
    '类型',
    '操作',
    '说明',
    '备注',
    '日期',
    '时间',
    '学期',
    '学年',
    '学分',
    '课程代码',
    '课程性质',
    '课程类别',
    '学时',
    '教学班',
    '是否通过',
    '项目',
    '项目名称',
    '代码',
    '名称',
    'status',
    'id',
    'type',
    'code',
  };

  static const _credentialContainerKeys = {
    'allowcredentials',
    'excludecredentials',
  };

  /// 严格对齐 ECMA-262 `\s` 及控制空白（含 BOM `U+FEFF`），供键名归一化与特征位扫描共用。
  static bool _isUnicodeWhitespace(int c) {
    if (c <= 0x20) return true;
    if (c < 0xA0) return false;
    return c == 0xA0 ||
        c == 0x1680 ||
        (c >= 0x2000 && c <= 0x200A) ||
        c == 0x2028 ||
        c == 0x2029 ||
        c == 0x202F ||
        c == 0x205F ||
        c == 0x3000 ||
        c == 0xFEFF;
  }

  /// 当正文因缓冲过载或流中断截断时，检查末尾是否存在 1–3 字节残缺 UTF-8 序列。
  /// 仅裁剪末尾残缺多字节前缀；正文中间的损坏字节不会被忽略。
  static Uint8List? trimIncompleteTrailingUtf8(Uint8List bytes) {
    final len = bytes.length;
    if (len == 0) return null;
    var cont = 0;
    var index = len - 1;
    while (index >= 0 && cont < 3 && (bytes[index] & 0xC0) == 0x80) {
      cont++;
      index--;
    }
    if (index < 0) return null;
    final lead = bytes[index];
    final expectedCont = lead >= 0xC2 && lead <= 0xDF
        ? 1
        : lead >= 0xE0 && lead <= 0xEF
        ? 2
        : lead >= 0xF0 && lead <= 0xF4
        ? 3
        : 0;
    if (expectedCont == 0 || cont >= expectedCont) return null;
    return Uint8List.sublistView(bytes, 0, index);
  }

  /// 严格按 UTF-8 解码；当 [allowTruncatedTail] 为真时，允许先裁剪末尾 1–3 字节残缺多字节序列后再严格解码。
  static String? decodeStrictUtf8(
    Uint8List bytes, {
    required bool allowTruncatedTail,
  }) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      if (!allowTruncatedTail) return null;
      final trimmed = trimIncompleteTrailingUtf8(bytes);
      if (trimmed == null) return null;
      try {
        return utf8.decode(trimmed);
      } on FormatException {
        return null;
      }
    }
  }

  static String _normalizeKey(String key) {
    var needsTransform = false;
    for (var i = 0; i < key.length; i++) {
      final c = key.codeUnitAt(i);
      if ((c >= 0x41 && c <= 0x5A) ||
          c == 0x2D ||
          c == 0x5F ||
          _isUnicodeWhitespace(c)) {
        needsTransform = true;
        break;
      }
    }
    if (!needsTransform) return key;
    final buffer = StringBuffer();
    for (var i = 0; i < key.length; i++) {
      final c = key.codeUnitAt(i);
      if (c == 0x2D || c == 0x5F || _isUnicodeWhitespace(c)) {
        continue;
      }
      if (c >= 0x41 && c <= 0x5A) {
        buffer.writeCharCode(c + 32);
      } else {
        buffer.writeCharCode(c);
      }
    }
    return buffer.toString();
  }

  /// 字段名的匹配只用于诊断副本，绝不修改业务请求或响应。
  static String? replacementForKey(String key) {
    final normalized = _normalizeKey(key);
    if (_secretKeys.contains(normalized) ||
        normalized.endsWith('password') ||
        normalized.endsWith('privatekey') ||
        normalized.endsWith('passkey') ||
        normalized.endsWith('secret') ||
        normalized.endsWith('token')) {
      return secret;
    }
    if (_personalKeys.contains(normalized)) return personal;
    return null;
  }

  static int _scanFlags(String input) {
    var flags = 0;
    var digitRun = 0;
    for (var i = 0; i < input.length; i++) {
      final c = input.codeUnitAt(i);
      if (c >= 0x30 && c <= 0x39) {
        digitRun++;
        if (digitRun >= 11) flags |= _flagDigitRun11;
        continue;
      }
      digitRun = 0;
      switch (c) {
        case 0x22: // "
          flags |= _flagQuote;
        case 0x3A: // :
          flags |= _flagAsciiColon;
        case 0xFF1A: // ：
          flags |= _flagFullColon;
        case 0x3D: // =
          flags |= _flagEquals;
        case 0x3C: // <
          flags |= _flagLt;
        case 0x25: // %
          flags |= _flagPercent;
        case 0x40: // @
          flags |= _flagAt;
        case 0x2F: // /
          flags |= _flagSlash;
        case 0x2D: // -
          flags |= _flagDash;
        case 0x2E: // .
          flags |= _flagDot;
        default:
          if (_isUnicodeWhitespace(c)) flags |= _flagSpace;
      }
    }
    return flags;
  }

  static int _firstNonWhitespace(String input) {
    for (var i = 0; i < input.length; i++) {
      final c = input.codeUnitAt(i);
      if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) return c;
    }
    return -1;
  }

  static int _lastNonWhitespace(String input) {
    for (var i = input.length - 1; i >= 0; i--) {
      final c = input.codeUnitAt(i);
      if (c != 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) return c;
    }
    return -1;
  }

  static bool _isAssignmentDelimiter(String source, int index) {
    final c = source.codeUnitAt(index);
    if (c < 0x80) {
      return c == 0x20 ||
          c == 0x09 ||
          c == 0x0A ||
          c == 0x0D ||
          c == 0x0B ||
          c == 0x0C ||
          c == 0x26 || // &
          c == 0x3B || // ;
          c == 0x2C || // ,
          c == 0x3C || // <
          c == 0x3E || // >
          c == 0x22 || // "
          c == 0x27 || // '
          c == 0x5B || // [
          c == 0x5D || // ]
          c == 0x7B || // {
          c == 0x7D; // }
    }
    return c == 0xFF0C || // ，
        c == 0xFF1B || // ；
        c == 0x3002 || // 。
        c == 0xFF01 || // ！
        c == 0xFF1F || // ？
        _assignmentDelimiterPattern.hasMatch(source[index]);
  }

  /// 递归清洗结构化诊断；保留 null、列表、数字和未知的非敏感字段。
  static Object? value(
    Object? input, {
    String? key,
    bool credentialContext = false,
  }) {
    credentialContext =
        credentialContext ||
        _credentialContainerKeys.contains(key?.toLowerCase());
    if (credentialContext && key?.toLowerCase() == 'id') return secret;
    final replacement = key == null ? null : replacementForKey(key);
    if (replacement != null) {
      return input == null ? null : replacement;
    }
    if (input == null || input is bool) return input;
    if (input is num) return input.isFinite ? input : input.toString();
    if (input is String) {
      if (key == 'body_base64') {
        try {
          final bytes = base64Decode(input);
          // UTF-8 中文不是 ASCII，但仍是必须脱敏的文本；优先严格解码，
          // 末尾 1–3 字节截断残缺多字节序列裁剪后再严格解码，
          // 不能用 ASCII 字节比例把截断的中文 JSON/HTML 误判为二进制。
          final decodedUtf8 = decodeStrictUtf8(bytes, allowTruncatedTail: true);
          if (decodedUtf8 != null) {
            var controls = 0;
            for (var i = 0; i < decodedUtf8.length; i++) {
              final unit = decodedUtf8.codeUnitAt(i);
              if ((unit < 32 && unit != 9 && unit != 10 && unit != 13) ||
                  unit == 127) {
                controls++;
              }
            }
            if (decodedUtf8.isEmpty || controls / decodedUtf8.length < 0.05) {
              final cleaned = text(
                decodedUtf8,
                credentialContext: credentialContext,
              );
              return cleaned == decodedUtf8
                  ? input
                  : base64Encode(utf8.encode(cleaned));
            }
          }
          // 二进制附件不做字符串正则替换；看起来是文本的实体仍必须脱敏，
          // 防止损坏编码或嵌套 base64 绕过凭据清洗。
          var printable = 0;
          for (var i = 0; i < bytes.length; i++) {
            final byte = bytes[i];
            if ((byte >= 32 && byte <= 126) ||
                byte == 9 ||
                byte == 10 ||
                byte == 13) {
              printable++;
            }
          }
          if (bytes.isEmpty || printable / bytes.length < 0.85) return input;
          final decoded = latin1.decode(bytes);
          final cleaned = text(decoded, credentialContext: credentialContext);
          return cleaned == decoded
              ? input
              : base64Encode(latin1.encode(cleaned));
        } catch (_) {
          return '[INVALID_BASE64]';
        }
      }
      return text(input, credentialContext: credentialContext);
    }
    if (input is Enum) return input.name;
    if (input is Map) {
      credentialContext =
          credentialContext ||
          input.containsKey('rawId') ||
          input['type'] == 'public-key' ||
          _credentialEndpoint(input['url']) ||
          input['request'] is Map &&
              _credentialEndpoint((input['request'] as Map)['url']);
      return <String, Object?>{
        for (final entry in input.entries)
          text(entry.key.toString()):
              key == 'headers' &&
                  entry.key.toString().toLowerCase() == 'location'
              ? value(entry.value)
              : value(
                  entry.value,
                  key: entry.key.toString(),
                  credentialContext: credentialContext,
                ),
      };
    }
    if (input is Iterable) {
      return input
          .map((item) => value(item, credentialContext: credentialContext))
          .toList();
    }
    return text(input.toString());
  }

  /// 保留完整正文和换行。有效 JSON 走结构化遍历，畸形 JSON 按原文区间替换。
  static String text(String input, {bool credentialContext = false}) {
    // 任意有效脱敏模式（含最短敏感键 xm=a / id:x）至少 4 字符；严格等价快速返回。
    if (input.length < 4) return input;

    // 有效顶层 JSON 对象/数组优先走结构化遍历，避免大 JSON 的 O(N*D) 区间扫描和
    // 外层重复正则匹配；叶子字符串仍走完整 text()，保证嵌套 HTML/URL/编码/JSON 不漏。
    final first = _firstNonWhitespace(input);
    final last = _lastNonWhitespace(input);
    if ((first == 0x7B && last == 0x7D) || (first == 0x5B && last == 0x5D)) {
      final structured = _tryRedactStructuredJson(
        input,
        credentialContext: credentialContext,
      );
      if (structured != null) return structured;
    }

    var output = input;
    var flags = _scanFlags(output);

    if ((flags & _flagQuote) != 0 && (flags & _flagAsciiColon) != 0) {
      final afterJson = _redactJsonRanges(
        output,
        credentialContext: credentialContext,
      );
      if (!identical(afterJson, output)) {
        output = afterJson;
        flags = _scanFlags(output);
      }
    }
    if ((flags & _flagLt) != 0) {
      final afterHtml = _redactHtml(output);
      if (!identical(afterHtml, output)) {
        output = afterHtml;
        flags = _scanFlags(output);
      }
    }
    if ((flags & _flagAsciiColon) != 0) {
      final afterMultipart = _redactMultipart(output);
      if (!identical(afterMultipart, output)) {
        output = afterMultipart;
        flags = _scanFlags(output);
      }
    }
    if (((flags & _flagPercent) != 0 || credentialContext) &&
        (flags & _flagEquals) != 0) {
      final afterEncoded = _redactEncodedValues(
        output,
        credentialContext: credentialContext,
      );
      if (!identical(afterEncoded, output)) {
        output = afterEncoded;
        flags = _scanFlags(output);
      }
    }
    if ((flags & _flagAsciiColon) != 0 &&
        (flags & _flagSlash) != 0 &&
        output.contains('://')) {
      output = output.replaceAllMapped(_urlPattern, (match) => _url(match[0]!));
    }
    if ((flags & _flagDash) != 0 && output.contains('-----')) {
      output = output.replaceAll(_pemPrivateKeyPattern, secret);
    }
    if ((flags & _flagDot) != 0 && output.contains('eyJ')) {
      output = output.replaceAll(_jwtPattern, secret);
    }
    if ((flags & (_flagAsciiColon | _flagEquals)) != 0) {
      output = output.replaceAllMapped(
        _headerLinePattern,
        (match) => '${match[0]!.split(_headerSplitPattern).first}: $secret',
      );
    }
    if ((flags & _flagSpace) != 0 && output.length >= 7) {
      output = output.replaceAll(_bearerBasicPattern, secret);
    }
    // URL、表单和普通异常中的 key=value 保留字段名与分隔符。
    if ((flags & (_flagEquals | _flagAsciiColon | _flagFullColon)) != 0) {
      output = _redactAssignments(output, flags: flags);
    }
    // 不改端口、耗时、原生地址；只处理明确的个人编号与联系方式。
    if ((flags & _flagDigitRun11) != 0) {
      output = output.replaceAll(_studentIdPattern, personal);
      output = output.replaceAll(_phonePattern, personal);
      output = output.replaceAll(_idCardPattern, personal);
    }
    if ((flags & _flagAt) != 0 &&
        (flags & _flagDot) != 0 &&
        output.length >= 6) {
      output = output.replaceAll(_emailPattern, personal);
    }
    return output;
  }

  static String? _tryRedactStructuredJson(
    String source, {
    required bool credentialContext,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } catch (_) {
      // 畸形/截断 JSON 回退到原文区间清洗，保留错误位置附近诊断信息。
      return null;
    }
    if (decoded is! Map && decoded is! List) return null;
    var changed = false;
    final keyCache = <String, (String, String, String?)>{};
    final redacted = _redactJsonNode(
      decoded,
      credentialContext: credentialContext,
      keyCache: keyCache,
      onChanged: () => changed = true,
    );
    return changed ? jsonEncode(redacted) : source;
  }

  static bool _isSensitiveNumericId(num value) {
    if (!value.isFinite) return false;
    final int integer;
    switch (value) {
      case int():
        integer = value;
      case double():
        if (value != value.truncateToDouble()) return false;
        final abs = value.abs();
        // 11–18 位整数必然落在 [1e10, 1e18) 内，安全位于 int64 表示范围内。
        if (abs < 10000000000.0 || abs >= 1e18) return false;
        integer = value.truncate();
    }
    if (integer < 10000000000 && integer > -10000000000) return false;
    final digits = integer.abs().toString();
    return digits.length == 12 ||
        digits.length == 18 ||
        (digits.length == 11 &&
            digits.codeUnitAt(0) == 0x31 &&
            digits.codeUnitAt(1) >= 0x33 &&
            digits.codeUnitAt(1) <= 0x39);
  }

  static Object? _redactJsonNode(
    Object? node, {
    required bool credentialContext,
    required Map<String, (String, String, String?)> keyCache,
    required void Function() onChanged,
    String? parentKey,
  }) {
    if (node == null || node is bool) return node;
    if (node is num) {
      // 与裸数字个人编号规则保持一致，避免非敏感键下的 11 位手机号 / 12 位学号 / 18 位身份证号漏脱敏。
      if (_isSensitiveNumericId(node)) {
        onChanged();
        return personal;
      }
      return node;
    }
    if (node is String) {
      final cleaned = text(node, credentialContext: credentialContext);
      if (cleaned != node) onChanged();
      return cleaned;
    }
    if (node is List) {
      List<Object?>? copy;
      for (var i = 0; i < node.length; i++) {
        final item = node[i];
        var itemChanged = false;
        final cleaned = _redactJsonNode(
          item,
          credentialContext: credentialContext,
          keyCache: keyCache,
          onChanged: () => itemChanged = true,
        );
        if (itemChanged) {
          onChanged();
          copy ??= List<Object?>.of(node);
          copy[i] = cleaned;
        }
      }
      return copy ?? node;
    }
    if (node is Map) {
      final ctx =
          credentialContext ||
          node.containsKey('rawId') ||
          node['type'] == 'public-key' ||
          _credentialEndpoint(node['url']) ||
          (node['request'] is Map &&
              _credentialEndpoint((node['request'] as Map)['url']));
      final inHeaders = parentKey == 'headers';
      Map<String, Object?>? copy;
      var index = 0;
      for (final entry in node.entries) {
        final rawKey = entry.key.toString();
        final cached = keyCache[rawKey] ??= (
          text(rawKey),
          rawKey.toLowerCase(),
          replacementForKey(rawKey),
        );
        final (cleanedKey, lowerKey, baseReplacement) = cached;
        final keyChanged = cleanedKey != rawKey;
        final isHeaderLocation = inHeaders && lowerKey == 'location';
        final replacement = isHeaderLocation
            ? null
            : (ctx && lowerKey == 'id' ? secret : baseReplacement);
        Object? cleanedValue;
        var valueChanged = false;
        if (replacement != null) {
          if (entry.value != null && entry.value != replacement) {
            cleanedValue = replacement;
            valueChanged = true;
          } else {
            cleanedValue = entry.value;
          }
        } else if (_credentialContainerKeys.contains(lowerKey)) {
          cleanedValue = _redactJsonNode(
            entry.value,
            credentialContext: true,
            keyCache: keyCache,
            parentKey: lowerKey,
            onChanged: () => valueChanged = true,
          );
        } else {
          cleanedValue = _redactJsonNode(
            entry.value,
            credentialContext: isHeaderLocation ? false : ctx,
            keyCache: keyCache,
            parentKey: lowerKey,
            onChanged: () => valueChanged = true,
          );
        }
        if (keyChanged || valueChanged) {
          onChanged();
          if (copy == null) {
            copy = <String, Object?>{};
            var copied = 0;
            for (final prior in node.entries) {
              if (copied++ >= index) break;
              copy[prior.key.toString()] = prior.value;
            }
          }
          copy[cleanedKey] = cleanedValue;
        } else if (copy != null) {
          copy[cleanedKey] = cleanedValue;
        }
        index++;
      }
      return copy ?? node;
    }
    return node;
  }

  static String _url(String source) {
    // 保留路径和非敏感参数；按原始片段替换，避免编码/参数顺序变化掩盖故障。
    var result = source.replaceFirst(_urlUserInfoPattern, '$secret@');
    result = result.replaceAllMapped(_urlQueryParamPattern, (match) {
      String key;
      String contents;
      try {
        key = Uri.decodeComponent(match[2]!);
        contents = Uri.decodeComponent(match[3]!);
      } catch (_) {
        key = match[2]!;
        contents = match[3]!;
      }
      final replacement = replacementForKey(key);
      if (_isRoutingParameter(source, key, contents)) return match[0]!;
      if (replacement != null) return '${match[1]}${match[2]}=$replacement';
      if (contents.startsWith('http://') || contents.startsWith('https://')) {
        final cleaned = _url(contents);
        if (cleaned == contents) return match[0]!;
        return '${match[1]}${match[2]}=${match[3] == contents ? cleaned : Uri.encodeComponent(cleaned)}';
      }
      return match[0]!;
    });
    return result;
  }

  static String _redactAssignments(String source, {int? flags}) {
    final effectiveFlags = flags ?? _scanFlags(source);
    final tags = (effectiveFlags & _flagLt) != 0
        ? _htmlTagPattern.allMatches(source).toList()
        : const <RegExpMatch>[];
    var tagIndex = 0;
    final urls =
        (effectiveFlags & _flagAsciiColon) != 0 &&
            (effectiveFlags & _flagSlash) != 0 &&
            source.contains('://')
        ? _urlPattern.allMatches(source).toList()
        : const <RegExpMatch>[];
    var urlIndex = 0;
    final multipartHeaders =
        (effectiveFlags & _flagAsciiColon) != 0 &&
            _multipartHeaderCheckPattern.hasMatch(source)
        ? _multipartHeaderLinePattern.allMatches(source).toList()
        : const <RegExpMatch>[];
    var headerIndex = 0;

    StringBuffer? result;
    var offset = 0;
    for (final match in _assignmentKeyPattern.allMatches(source)) {
      while (urlIndex < urls.length && urls[urlIndex].end <= match.start) {
        urlIndex++;
      }
      if (urlIndex < urls.length && urls[urlIndex].start <= match.start) {
        continue;
      }
      while (headerIndex < multipartHeaders.length &&
          multipartHeaders[headerIndex].end <= match.start) {
        headerIndex++;
      }
      if (headerIndex < multipartHeaders.length &&
          multipartHeaders[headerIndex].start <= match.start) {
        continue;
      }
      while (tagIndex < tags.length && tags[tagIndex].end <= match.start) {
        tagIndex++;
      }
      if (tagIndex < tags.length && tags[tagIndex].start <= match.start) {
        // HTML name/id 描述字段语义，不是个人值；由 _redactHtml 定点清洗。
        continue;
      }
      final replacement = replacementForKey(match[1]!);
      if (replacement == null ||
          match.end < offset ||
          match.end >= source.length) {
        continue;
      }
      final start = match.end;
      if (source.startsWith('[REDACTED_', start)) continue;
      var end = start;
      final quote = source[start] == '"' || source[start] == "'"
          ? source[start]
          : null;
      if (quote != null) {
        end = source.indexOf(quote, start + 1);
        end = end < 0 ? source.length : end + 1;
      } else {
        while (end < source.length && !_isAssignmentDelimiter(source, end)) {
          end++;
        }
      }
      if (end == start) continue;
      result ??= StringBuffer();
      result.write(source.substring(offset, start));
      result.write(quote == null ? replacement : '$quote$replacement$quote');
      offset = end;
    }
    if (result == null) return source;
    result.write(source.substring(offset));
    return result.toString();
  }

  static bool _credentialEndpoint(Object? value) {
    if (value is! String) return false;
    final path = Uri.tryParse(value)?.path.toLowerCase();
    return const {
      '/authserver/startassertion',
      '/authserver/finishassertion',
      '/authserver/startregister',
      '/authserver/finishregister',
    }.contains(path);
  }

  static String _redactJsonRanges(
    String source, {
    bool credentialContext = false,
  }) {
    if (!credentialContext &&
        source.trimLeft().startsWith('{') &&
        ((source.contains('"rawId"') &&
                _credentialRawIdPattern.hasMatch(source)) ||
            (source.contains('"public-key"') &&
                _credentialPublicKeyPattern.hasMatch(source)))) {
      credentialContext = true;
    }
    // 扫描字符串键和值的原文范围，不要求整份 JSON 有效；坏 JSON 也能脱敏。
    final ranges = <(int, int, String)>[];
    for (final match in _jsonKeyPattern.allMatches(source)) {
      String key;
      try {
        key = jsonDecode('"${match[1]}"') as String;
      } catch (_) {
        continue;
      }
      final start = match.end;
      if (start >= source.length) continue;
      final end = _valueEnd(source, start);
      if (end <= start) continue;
      final replacement = credentialContext && key.toLowerCase() == 'id'
          ? secret
          : replacementForKey(key);
      if (replacement != null) {
        ranges.add((start, end, jsonEncode(replacement)));
      } else if (_credentialContainerKeys.contains(key.toLowerCase())) {
        try {
          jsonDecode(source.substring(start, end));
          ranges.add((
            start,
            end,
            text(source.substring(start, end), credentialContext: true),
          ));
        } catch (_) {
          ranges.add((start, end, jsonEncode(secret)));
        }
      } else if (source[start] == '"') {
        try {
          final nested = jsonDecode(source.substring(start, end)) as String;
          final cleaned = text(nested, credentialContext: credentialContext);
          if (cleaned != nested) ranges.add((start, end, jsonEncode(cleaned)));
        } catch (_) {
          // 不完整字符串交给正文模式处理，不丢弃其余诊断原文。
        }
      }
    }
    if (ranges.isEmpty) return source;
    final result = StringBuffer();
    var offset = 0;
    for (final (start, end, replacement) in ranges) {
      if (start < offset) continue;
      result.write(source.substring(offset, start));
      result.write(replacement);
      offset = end;
    }
    result.write(source.substring(offset));
    return result.toString();
  }

  static String _redactEncodedValues(
    String source, {
    bool credentialContext = false,
  }) => source.replaceAllMapped(_encodedParamPattern, (match) {
    try {
      final key = Uri.decodeComponent(match[2]!);
      final decoded = Uri.decodeComponent(match[3]!);
      if (_isRoutingParameter(source, key, decoded)) return match[0]!;
      final replacement = credentialContext && key.toLowerCase() == 'id'
          ? secret
          : replacementForKey(key);
      final cleaned =
          replacement ?? text(decoded, credentialContext: credentialContext);
      return cleaned == decoded
          ? match[0]!
          : '${match[1]}${match[2]}=${Uri.encodeComponent(cleaned)}';
    } catch (_) {
      return match[0]!;
    }
  });

  static bool _isRoutingParameter(String source, String key, String value) =>
      key == 'name' &&
      value == 'loginTransit' &&
      Uri.tryParse(source)?.path == '/plat-pc/';

  static int _valueEnd(String source, int start) {
    var inString = false;
    var escaped = false;
    var depth = 0;
    final startsString = source[start] == '"';
    for (var index = start; index < source.length; index++) {
      final character = source[index];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (character == r'\') {
          escaped = true;
        } else if (character == '"') {
          inString = false;
          if (startsString && depth == 0) return index + 1;
        }
        continue;
      }
      if (character == '"') {
        inString = true;
      } else if (character == '{' || character == '[') {
        depth++;
      } else if (character == '}' || character == ']') {
        if (depth == 0) return index;
        if (--depth == 0) return index + 1;
      } else if (depth == 0 &&
          (character == ',' || character == '\n' || character == '\r')) {
        return index;
      }
    }
    return source.length;
  }

  static String _redactMultipart(String source) {
    if (!_multipartHeaderCheckPattern.hasMatch(source)) return source;
    return source.replaceAllMapped(_multipartBlockPattern, (match) {
      String? name;
      for (final attribute in _htmlAttributes.allMatches(match[2]!)) {
        if (attribute[1]!.toLowerCase() == 'name') {
          name = attribute[3] ?? attribute[4] ?? attribute[5];
          break;
        }
      }
      final replacement = name == null ? null : replacementForKey(name);
      return replacement == null
          ? match[0]!
          : '${match[1]}${match[2]}$replacement';
    });
  }

  static String _htmlText(String value) => value
      .replaceAll(_htmlTagPattern, '')
      .replaceAll('&nbsp;', ' ')
      .replaceAllMapped(_htmlNumericEntityPattern, (m) {
        final code = int.tryParse(m[1] ?? m[2]!, radix: m[1] == null ? 10 : 16);
        return code == null || code > 0x10ffff
            ? m[0]!
            : String.fromCharCode(code);
      })
      .trim();

  static String? _controlReplacement(String tag) {
    final attributes = {
      for (final match in _htmlAttributes.allMatches(tag))
        match[1]!.toLowerCase(): _htmlText(match[3] ?? match[4] ?? match[5]!),
    };
    if (attributes['type']?.toLowerCase() == 'password') return secret;
    final name = attributes['name'] ?? attributes['id'];
    return name == null ? null : replacementForKey(name);
  }

  static String _redactHtml(String source) {
    if (!source.contains('<')) return source;
    var output = source.replaceAllMapped(_htmlOpenTagPattern, (match) {
      final tag = match[0]!;
      final control = _htmlControlTagPattern.hasMatch(tag)
          ? _controlReplacement(tag)
          : null;
      return tag.replaceAllMapped(_htmlAttributes, (attribute) {
        final key = attribute[1]!.toLowerCase();
        // name/id 是页面字段名；只修改对应 value/content 或明确敏感属性。
        if (key == 'name' || key == 'id' || key == 'type') {
          return attribute[0]!;
        }
        final replacement =
            (key == 'value' || key == 'content') && control != null
            ? control
            : replacementForKey(key.replaceFirst(_dataAttrPrefixPattern, ''));
        if (replacement == null) return attribute[0]!;
        final quote = attribute[3] != null
            ? '"'
            : attribute[4] != null
            ? "'"
            : '';
        return '${attribute[1]}${attribute[2]}$quote$replacement$quote';
      });
    });
    output = output.replaceAllMapped(_htmlTextareaPattern, (match) {
      final replacement = _controlReplacement(match[1]!);
      return replacement == null
          ? match[0]!
          : '${match[1]}$replacement${match[3]}';
    });
    // 学校页面也会用 td 写表头。只有识别为标题行时才建立列规则；
    // “姓名 / 某人”这种键值行仍清洗同一行的值，不把下一列标题误删。
    return output.replaceAllMapped(_htmlTablePattern, (table) {
      final sensitiveColumns = <int, String>{};
      return table[0]!.replaceAllMapped(_htmlRowPattern, (row) {
        final matches = _htmlCellPattern.allMatches(row[0]!).toList();
        final labels = matches
            .map(
              (cell) =>
                  _htmlText(cell[2]!).replaceAll(_trailingColonPattern, ''),
            )
            .toList();
        final replacements = labels.map(replacementForKey).toList();
        final sensitiveCount = replacements.whereType<String>().length;
        final knownHeadingCells = labels.every(
          (label) =>
              replacementForKey(label) != null ||
              _ordinaryHeadings.contains(label.toLowerCase()),
        );
        var adjacentLabels = false;
        for (var i = 1; i < replacements.length; i++) {
          if (replacements[i] != null && replacements[i - 1] != null) {
            adjacentLabels = true;
            break;
          }
        }
        final heading =
            matches.any((cell) => cell[1]!.toLowerCase().startsWith('<th')) ||
            sensitiveCount > 0 && knownHeadingCells ||
            adjacentLabels;
        var column = 0;
        var cellIndex = 0;
        String? pending;
        return row[0]!.replaceAllMapped(_htmlCellPattern, (cell) {
          final index = column;
          final spanAttribute = _htmlAttributes
              .allMatches(cell[1]!)
              .where((attribute) => attribute[1]!.toLowerCase() == 'colspan')
              .firstOrNull;
          final span = spanAttribute == null
              ? 1
              : (int.tryParse(
                          spanAttribute[3] ??
                              spanAttribute[4] ??
                              spanAttribute[5]!,
                        ) ??
                        1)
                    .clamp(1, 1000);
          column += span;
          final label = replacements[cellIndex++];
          if (heading) {
            if (label != null) {
              for (var offset = 0; offset < span; offset++) {
                sensitiveColumns[index + offset] = label;
              }
            }
            return cell[0]!;
          }
          if (label != null) {
            pending = label;
            return cell[0]!;
          }
          String? replacement = pending;
          if (replacement == null) {
            for (var offset = 0; offset < span; offset++) {
              final columnReplacement = sensitiveColumns[index + offset];
              if (columnReplacement != null) {
                replacement = columnReplacement;
                break;
              }
            }
          }
          pending = null;
          return replacement == null
              ? cell[0]!
              : '${cell[1]}$replacement${cell[3]}';
        });
      });
    });
  }
}
