import 'package:flutter/material.dart';

/// Root detail/reader pages need a return notification for Android system back
/// as well as an explicit Navigator pop.
final appPageObserver = RouteObserver<ModalRoute<dynamic>>();
