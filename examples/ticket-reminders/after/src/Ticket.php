<?php

declare(strict_types=1);

namespace App;

final class Ticket
{
    public function __construct(
        public readonly string $title,
        public readonly string $agentEmail,
        public bool $isOpen,
        public \DateTimeImmutable $updatedAt,
        public ?\DateTimeImmutable $remindedAt = null,
    ) {
    }
}
