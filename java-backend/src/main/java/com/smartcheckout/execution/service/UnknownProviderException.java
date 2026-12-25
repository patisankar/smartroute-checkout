package com.smartcheckout.execution.service;

public class UnknownProviderException extends RuntimeException {
    public UnknownProviderException(String providerKey) { super("Unsupported provider: " + providerKey); }
}
