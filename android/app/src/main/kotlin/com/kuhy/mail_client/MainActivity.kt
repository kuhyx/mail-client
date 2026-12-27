package com.kuhy.mail_client

import android.content.Context
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context) = MailEngine.get(context)
}
