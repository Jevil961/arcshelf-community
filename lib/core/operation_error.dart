import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import '../services/device_conditions.dart';

String operationError(Object error) {
  if (error is DownloadPolicyException) return error.message;
  if (error is DioException) {
    if (CancelToken.isCancel(error)) return '操作已取消';
    if (error.type == DioExceptionType.badCertificate)
      return '安全连接校验失败，请检查证书后重试';
    if (error.response?.statusCode == 401 || error.response?.statusCode == 403)
      return '来源拒绝访问，请检查来源或切换线路';
    if (error.response?.statusCode == 404) return '来源文件已不存在，请刷新目录';
    return '网络连接失败，请检查网络后重试';
  }
  if (error is FileSystemException)
    return error.osError?.errorCode == 28
        ? '存储空间不足，请清理后继续'
        : '文件无法读写，请检查保存位置与目录授权';
  final message = error is PlatformException
      ? error.message
      : error is FormatException
      ? error.message
      : error is StateError
      ? error.message
      : null;
  if (message != null &&
      message.length <= 180 &&
      RegExp(r'[\u4e00-\u9fff]').hasMatch(message) &&
      !RegExp(r'https?://|DioException|StackTrace|/data/|[A-Z]:\\')
          .hasMatch(message))
    return message;
  return '操作未完成，请重试';
}
