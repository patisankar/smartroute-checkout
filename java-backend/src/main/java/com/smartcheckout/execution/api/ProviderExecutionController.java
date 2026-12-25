package com.smartcheckout.execution.api;

import com.smartcheckout.execution.service.ProviderExecutionService;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/internal/v1/provider-executions")
public class ProviderExecutionController {
    private final ProviderExecutionService service;

    public ProviderExecutionController(ProviderExecutionService service) {
        this.service = service;
    }

    @PostMapping
    @ResponseStatus(HttpStatus.OK)
    public ProviderExecutionResponse execute(@Valid @RequestBody ProviderExecutionRequest request) {
        return service.execute(request);
    }
}
