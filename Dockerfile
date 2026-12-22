FROM maven:3.8.6-openjdk-8-slim AS builder

WORKDIR /workspace

COPY pom.xml ./
RUN mvn dependency:go-offline -B

COPY src ./src
RUN mvn clean package -DskipTests -B

FROM amazoncorretto:8

LABEL org.opencontainers.image.title="resortsl" \
      org.opencontainers.image.description="ResortsLite - legacy resort booking demo (Java 8 / Spring Boot 2.7.x)" \
      org.opencontainers.image.vendor="ResortsL"

ENV TZ=UTC \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    JAVA_OPTS="-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0" \
    SPRING_PROFILES_ACTIVE=prod

RUN useradd --system --no-create-home --shell /bin/sh resortsl \
    && mkdir -p /app/reports /app/backups \
    && chown -R resortsl:resortsl /app

WORKDIR /app

COPY --from=builder /workspace/target/resortsLite-1.0.0.jar app.jar

EXPOSE 8080

USER resortsl

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar"]
