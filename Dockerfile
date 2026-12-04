# syntax=docker/dockerfile:1

# ---- Build stage: Maven on Java 8 (the project's java.version is 1.8) ----
FROM maven:3.8.6-openjdk-8-slim AS builder
WORKDIR /workspace

# Resolve dependencies first so that this layer is cached until pom.xml changes
COPY pom.xml .
RUN mvn -B dependency:go-offline

# Build the Spring Boot executable jar (spring-boot-maven-plugin repackage)
COPY src ./src
RUN mvn -B clean package -DskipTests

# ---- Runtime stage ----
FROM amazoncorretto:8

WORKDIR /app

# Report and backup directories (REPORT_PATH and BACKUP_PATH), writable by the non-root user
RUN mkdir -p /app/reports /app/backups \
    && chown -R 1001:1001 /app

COPY --from=builder --chown=1001:1001 /workspace/target/*.jar app.jar

ENV JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8 -Djava.security.egd=file:/dev/./urandom" \
    SPRING_PROFILES_ACTIVE=prod \
    LOGGING_LEVEL_ROOT=INFO \
    REPORT_PATH=/app/reports \
    BACKUP_PATH=/app/backups \
    TZ=UTC \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

USER 1001:1001

EXPOSE 8080

# exec: java (not the shell) is the first process and receives SIGTERM for a graceful shutdown
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
