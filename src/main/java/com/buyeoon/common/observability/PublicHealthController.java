package com.buyeoon.common.observability;

import java.util.Map;
import org.springframework.boot.actuate.autoconfigure.web.server.ConditionalOnManagementPort;
import org.springframework.boot.actuate.autoconfigure.web.server.ManagementPortType;
import org.springframework.boot.health.actuate.endpoint.HealthEndpoint;
import org.springframework.boot.health.actuate.endpoint.HttpCodeStatusMapper;
import org.springframework.boot.health.contributor.Status;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@ConditionalOnManagementPort(ManagementPortType.DIFFERENT)
public class PublicHealthController {

	private final HealthEndpoint healthEndpoint;
	private final HttpCodeStatusMapper statusMapper;

	public PublicHealthController(HealthEndpoint healthEndpoint, HttpCodeStatusMapper statusMapper) {
		this.healthEndpoint = healthEndpoint;
		this.statusMapper = statusMapper;
	}

	@GetMapping("/actuator/health")
	public ResponseEntity<Map<String, String>> health() {
		Status status = healthEndpoint.health().getStatus();
		return ResponseEntity.status(statusMapper.getStatusCode(status)).body(Map.of("status", status.getCode()));
	}
}
