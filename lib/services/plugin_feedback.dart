import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

/// Recoverable plugin errors belong in the UI; transport internals do not.
String pluginErrorText(Object error) {
  if (error is DioException) {
    final status = error.response?.statusCode;
    if (status == 403 || status == 429) {
      return '下载服务暂时限制了访问，请稍后重试';
    }
    if (status == 404) return '作者已移动或删除此文件，请刷新插件资料';
    return switch (error.type) {
      DioExceptionType.cancel => '下载已取消',
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '连接超时，请检查网络后重试',
      DioExceptionType.badCertificate => '连接未通过安全验证，请检查设备时间或稍后重试',
      _ => '暂时无法连接下载服务，请联网后重试',
    };
  }
  if (error is SocketException) return '网络连接不可用，请联网后重试';
  if (error is FormatException) return error.message;
  if (error is StateError) return error.message.toString();
  if (error is PlatformException) return error.message ?? '插件操作未完成，请重试';
  return '插件操作未完成，请重试';
}
