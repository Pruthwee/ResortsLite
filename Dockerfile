# syntax=docker/dockerfile:1

# ---- Build stage: Maven on Java 8 ----
FROM maven:3.8.6-openjdk-8-slim AS builder
WORKDIR /workspace

# Resolve dependencies first so that this layer is cached
COPY pom.xml .
RUN mvn -B dependency:go-offline

COPY src ./src
RUN mvn -B clean package -DskipTests

# ---- Runtime stage: Amazon Corretto 8 ----
FROM amazoncorretto:8

# Spring Boot repackaged jar (spring-boot-maven-plugin), run with java -jar
WORKDIR /app
COPY --from=builder /workspace/target/*.jar app.jar

# Writable directories for the report and backup paths (REPORT_PATH, BACKUP_PATH), owned by the non-root user
RUN mkdir -p /app/reports /app/backups \
    && chown -R 1001:1001 /app

ENV JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -Dfile.encoding=UTF-8 -Djava.security.egd=file:/dev/./urandom" \
    TZ=UTC \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    SPRING_PROFILES_ACTIVE=prod \
    LOGGING_LEVEL_ROOT=INFO \
    SERVER_PORT=8080 \
    REPORT_PATH=/app/reports \
    BACKUP_PATH=/app/backups

USER 1001:1001

EXPOSE 8080

# exec: java (not the shell) is PID 1 and receives SIGTERM for a graceful shutdown
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
