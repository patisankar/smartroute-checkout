package com.smartcheckout.execution.security;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

@Component
public class ServiceTokenFilter extends OncePerRequestFilter {
    private final byte[] expectedServiceToken;
    private final byte[] expectedMcpToken;

    public ServiceTokenFilter(
            @Value("${app.service-token}") String serviceToken,
            @Value("${app.mcp-service-token}") String mcpServiceToken) {
        this.expectedServiceToken = serviceToken.getBytes(StandardCharsets.UTF_8);
        this.expectedMcpToken = mcpServiceToken.getBytes(StandardCharsets.UTF_8);
    }

    @Override
    protected boolean shouldNotFilter(HttpServletRequest request) {
        String path = request.getRequestURI();
        return !path.startsWith("/internal/") && !path.equals("/mcp") && !path.startsWith("/mcp/");
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        boolean mcpRequest = request.getRequestURI().equals("/mcp") || request.getRequestURI().startsWith("/mcp/");
        String headerName = mcpRequest ? "X-Mcp-Service-Token" : "X-Service-Token";
        byte[] expectedToken = mcpRequest ? expectedMcpToken : expectedServiceToken;
        String token = request.getHeader(headerName);
        byte[] provided = token == null ? new byte[0] : token.getBytes(StandardCharsets.UTF_8);
        if (!MessageDigest.isEqual(expectedToken, provided)) {
            response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
            response.setContentType(MediaType.APPLICATION_JSON_VALUE);
            response.getWriter().write("{\"error\":\"unauthorized service call\"}");
            return;
        }
        chain.doFilter(request, response);
    }
}
