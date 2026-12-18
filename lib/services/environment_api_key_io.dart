import 'dart:io';

String environmentApiKey(String variableName) =>
    Platform.environment[variableName] ?? '';
