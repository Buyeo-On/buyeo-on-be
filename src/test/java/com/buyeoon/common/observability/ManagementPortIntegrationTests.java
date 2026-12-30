package com.buyeoon.common.observability;

import static org.assertj.core.api.Assertions.assertThat;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.concurrent.atomic.AtomicBoolean;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.health.contributor.Health;
import org.springframework.boot.health.contributor.HealthIndicator;
import org.springframework.boot.micrometer.metrics.test.autoconfigure.AutoConfigureMetrics;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.boot.test.web.server.LocalManagementPort;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.context.annotation.Bean;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT, properties = {"management.server.port=0",
		"management.endpoints.web.exposure.include=health,prometheus",
		"management.metrics.distribution.percentiles-histogram.http.server.requests=true"})
@AutoConfigureMetrics
class ManagementPortIntegrationTests {

	private final HttpClient http = HttpClient.newHttpClient();

	@LocalServerPort
	private int serverPort;

	@LocalManagementPort
	private int managementPort;

	@Autowired
	private AtomicBoolean down;

	@Test
	void exposesPrometheusOnlyOnTheManagementPort() throws Exception {
		assertThat(serverPort).isNotEqualTo(managementPort);

		HttpResponse<String> health = get(serverPort, "/actuator/health");
		assertThat(health.statusCode()).isEqualTo(200);
		assertThat(health.body()).isEqualTo("{\"status\":\"UP\"}");

		HttpResponse<String> metrics = get(managementPort, "/actuator/prometheus");
		assertThat(metrics.statusCode()).isEqualTo(200);
		assertThat(metrics.body()).contains("jvm_memory_used_bytes", "http_server_requests_seconds_bucket");

		HttpResponse<String> publicMetrics = get(serverPort, "/actuator/prometheus");
		assertThat(publicMetrics.statusCode()).isEqualTo(401);
		assertThat(publicMetrics.body()).doesNotContain("jvm_memory_used_bytes");
	}

	@Test
	void publicHealthReturnsUnavailableWithoutHealthDetails() throws Exception {
		down.set(true);
		try {
			HttpResponse<String> health = get(serverPort, "/actuator/health");
			assertThat(health.statusCode()).isEqualTo(503);
			assertThat(health.body()).isEqualTo("{\"status\":\"DOWN\"}");
		} finally {
			down.set(false);
		}
	}

	private HttpResponse<String> get(int port, String path) throws Exception {
		HttpRequest request = HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + port + path)).build();
		return http.send(request, HttpResponse.BodyHandlers.ofString());
	}

	@TestConfiguration
	static class HealthTestConfig {

		@Bean
		AtomicBoolean testHealthDown() {
			return new AtomicBoolean();
		}

		@Bean
		HealthIndicator testHealthIndicator(AtomicBoolean testHealthDown) {
			return () -> testHealthDown.get()
					? Health.down().withDetail("internal", "not public").build()
					: Health.up().build();
		}
	}
}
