enum ToolPerm { allow, ask, deny }

ToolPerm permOf(String? raw) => ToolPerm.values.firstWhere(
      (permission) => permission.name == raw,
      orElse: () => ToolPerm.allow,
    );
