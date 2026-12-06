package com.arcshelf.community

/** Fail closed before giving the installer access to an APK from either entry point. */
internal object ApkInstallPolicy {
    private val fingerprintPattern = Regex("[0-9a-f]{64}")

    fun verify(
        installedPackage: String,
        archivePackage: String,
        installedSigners: Set<String>,
        archiveSigners: Set<String>,
    ) {
        require(installedPackage.isNotBlank() && archivePackage == installedPackage) {
            "安装包与当前应用不一致，请选择当前版本对应的 APK"
        }
        // These application identities use one stable signer on every Android API.
        // Comparing actual signers avoids trusting a historical/retired certificate.
        require(installedSigners.size == 1 && archiveSigners.size == 1 &&
            installedSigners == archiveSigners &&
            installedSigners.all { it.matches(fingerprintPattern) }
        ) {
            "安装包签名与当前应用不一致，已拒绝安装"
        }
    }
}
