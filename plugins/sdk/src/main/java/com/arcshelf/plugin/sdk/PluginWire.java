package com.arcshelf.plugin.sdk;

import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;

/** Stable API 1 wire contract. JSON is streamed outside Binder's transaction buffer. */
public final class PluginWire {
    public static final String ACTION = "com.arcshelf.plugin.SOURCE_V1";
    public static final String DESCRIPTOR = "com.arcshelf.plugin.ISourcePlugin.v1";
    public static final int EXECUTE = IBinder.FIRST_CALL_TRANSACTION;
    public static final int CANCEL = EXECUTE + 1;
    public static final int MAX_RESPONSE_BYTES = 8 * 1024 * 1024;
    private PluginWire() {}

    public abstract static class Server extends Binder {
        protected abstract ParcelFileDescriptor execute(String request) throws Exception;
        protected abstract void cancel(String requestId);
        protected abstract void authorize(int uid);
        @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                throws RemoteException {
            if (code == INTERFACE_TRANSACTION) { reply.writeString(DESCRIPTOR); return true; }
            if (code != EXECUTE && code != CANCEL) return super.onTransact(code, data, reply, flags);
            data.enforceInterface(DESCRIPTOR);
            authorize(Binder.getCallingUid());
            String value = data.readString();
            if (value == null || value.length() > 16384) throw new IllegalArgumentException("Request too large");
            if (code == CANCEL) { cancel(value); return true; }
            try (ParcelFileDescriptor fd = execute(value)) {
                reply.writeNoException();
                reply.writeParcelable(fd, android.os.Parcelable.PARCELABLE_WRITE_RETURN_VALUE);
            } catch (Exception e) { reply.writeException(new IllegalStateException("Plugin request failed", e)); }
            return true;
        }
    }

    public static ParcelFileDescriptor execute(IBinder binder, String request) throws RemoteException {
        Parcel data = Parcel.obtain(), reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESCRIPTOR); data.writeString(request);
            if (!binder.transact(EXECUTE, data, reply, 0)) throw new RemoteException("Unsupported plugin API");
            reply.readException();
            return reply.readParcelable(PluginWire.class.getClassLoader());
        } finally { data.recycle(); reply.recycle(); }
    }
    public static void cancel(IBinder binder, String requestId) {
        Parcel data = Parcel.obtain();
        try {
            data.writeInterfaceToken(DESCRIPTOR); data.writeString(requestId);
            binder.transact(CANCEL, data, null, IBinder.FLAG_ONEWAY);
        } catch (RemoteException ignored) {} finally { data.recycle(); }
    }
}
