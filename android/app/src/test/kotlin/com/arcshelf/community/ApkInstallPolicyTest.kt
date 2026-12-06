package com.arcshelf.community

import org.junit.Assert.assertThrows
import org.junit.Test

class ApkInstallPolicyTest {
    private val currentSigner = setOf("a".repeat(64))
    private val otherSigner = setOf("b".repeat(64))

    @Test
    fun acceptsSamePackageAndActualSigner() {
        ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.preview", currentSigner, currentSigner)
    }

    @Test
    fun previewRejectsProductionPackageEvenWhenSignerMatches() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.community", currentSigner, currentSigner)
        }
    }

    @Test
    fun productionRejectsPreviewPackage() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.community", "com.arcshelf.preview", currentSigner, currentSigner)
        }
    }

    @Test
    fun rejectsSamePackageWithDifferentOrRetiredSigner() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.preview", currentSigner, otherSigner)
        }
    }

    @Test
    fun rejectsUnsignedArchive() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.preview", currentSigner, emptySet())
        }
    }

    @Test
    fun rejectsAdditionalUntrustedSigner() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.preview", currentSigner, currentSigner + otherSigner)
        }
    }

    @Test
    fun rejectsMissingInstalledIdentity() {
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("", "", currentSigner, currentSigner)
        }
        assertThrows(IllegalArgumentException::class.java) {
            ApkInstallPolicy.verify("com.arcshelf.preview", "com.arcshelf.preview", emptySet(), emptySet())
        }
    }
}
