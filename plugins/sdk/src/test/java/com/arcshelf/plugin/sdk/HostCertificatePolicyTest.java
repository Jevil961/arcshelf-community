package com.arcshelf.plugin.sdk;

import static org.junit.Assert.assertThrows;
import static org.robolectric.Shadows.shadowOf;

import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.content.pm.SigningInfo;
import android.os.Build;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.android.controller.ServiceController;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowBinder;

/** Both IPC entries must honor the same optional caller policy on old and modern Android. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = {24, 28, 36})
public class HostCertificatePolicyTest {
    private static final int CALLER_UID = 10543;
    private static final String CALLER_PACKAGE = "org.example.independent.reader";
    private ServiceController<? extends SourcePluginService> controller;

    @Before public void setCaller() { ShadowBinder.setCallingUid(CALLER_UID); }

    @After public void destroyService() {
        if (controller != null) controller.destroy();
        ShadowBinder.reset();
    }

    @Test public void defaultProviderAcceptsCallerWithoutPackageOrCertificateLookup() {
        SourcePluginService service = start(OpenService.class);
        // Validation proceeds past authorization; even a caller invisible to PackageManager works.
        assertThrows(IllegalArgumentException.class, () -> service.openProviderRequest(null, null));
    }

    @Test public void defaultBinderAcceptsCallerWithoutPackageOrCertificateLookup() {
        authorizeBinder(start(OpenService.class));
    }

    @Test public void optedInPolicyRejectsUnknownCallerOnBothEntries() {
        SourcePluginService service = start(PinnedService.class);
        assertDeniedOnBothEntries(service);
    }

    @Test public void optedInPolicyAcceptsAnAuthorsOwnHostAndCertificate() throws Exception {
        PinnedService service = start(PinnedService.class);
        Signature certificate = new Signature("independent-host-signature".getBytes(StandardCharsets.UTF_8));
        installCaller(service, new Signature[] {certificate});
        service.acceptedDigest = digest(certificate);
        assertThrows(IllegalArgumentException.class, () -> service.openProviderRequest(null, null));
        authorizeBinder(service);
    }

    @Test public void optedInPolicyRejectsAnotherCertificateForTheSamePackage() {
        PinnedService service = start(PinnedService.class);
        installCaller(service, new Signature[] {new Signature(new byte[] {1, 2, 3})});
        service.acceptedDigest = "00".repeat(32);
        assertDeniedOnBothEntries(service);
    }

    @Test public void optedInPolicyWithNoAllowlistFailsClosed() {
        SourcePluginService service = start(EmptyAllowlistService.class);
        installCaller(service, new Signature[] {new Signature(new byte[] {4, 5, 6})});
        assertDeniedOnBothEntries(service);
    }

    @Test public void optedInPolicyRejectsMultipleCurrentSigners() throws Exception {
        PinnedService service = start(PinnedService.class);
        Signature first = new Signature(new byte[] {7, 8, 9});
        installCaller(service, new Signature[] {first, new Signature(new byte[] {10, 11, 12})});
        service.acceptedDigest = digest(first);
        assertDeniedOnBothEntries(service);
    }

    private <T extends SourcePluginService> T start(Class<T> type) {
        ServiceController<T> value = Robolectric.buildService(type).create();
        controller = value;
        return value.get();
    }

    private void authorizeBinder(SourcePluginService service) {
        PluginWire.Server server = (PluginWire.Server) service.onBind(new Intent(PluginWire.ACTION));
        server.authorize(CALLER_UID);
    }

    private void assertDeniedOnBothEntries(SourcePluginService service) {
        assertThrows(SecurityException.class, () -> service.openProviderRequest(null, null));
        assertThrows(SecurityException.class, () -> authorizeBinder(service));
    }

    @SuppressWarnings("deprecation")
    private void installCaller(SourcePluginService service, Signature[] certificates) {
        PackageInfo info = new PackageInfo();
        info.packageName = CALLER_PACKAGE;
        info.applicationInfo = new ApplicationInfo();
        info.applicationInfo.packageName = CALLER_PACKAGE;
        info.applicationInfo.uid = CALLER_UID;
        info.signatures = certificates;
        if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo = new SigningInfo();
            shadowOf(info.signingInfo).setSignatures(certificates);
        }
        shadowOf(service.getPackageManager()).installPackage(info);
    }

    private String digest(Signature certificate) throws Exception {
        byte[] bytes = MessageDigest.getInstance("SHA-256").digest(certificate.toByteArray());
        StringBuilder hex = new StringBuilder();
        for (byte value : bytes) hex.append(String.format("%02x", value & 255));
        return hex.toString();
    }

    public static class OpenService extends SourcePluginService {
        @Override public PackageManager getPackageManager() {
            throw new AssertionError("Open policy must not look up the caller certificate");
        }
        @Override protected Object executeRequest(String source, String method, JSONObject args) { return null; }
    }

    public static class EmptyAllowlistService extends SourcePluginService {
        @Override protected boolean requiresHostCertificateVerification() { return true; }
        @Override protected Object executeRequest(String source, String method, JSONObject args) { return null; }
    }

    public static class PinnedService extends EmptyAllowlistService {
        String acceptedDigest;
        @Override protected boolean isTrustedHost(String name, String certificateSha256) {
            return CALLER_PACKAGE.equals(name) && certificateSha256.equals(acceptedDigest);
        }
    }
}
