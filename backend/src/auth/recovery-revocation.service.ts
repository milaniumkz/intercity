import { Injectable, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { appleClientSecret } from './recovery-provider';
import { openProviderToken, queueProviderRevocation } from './recovery-token';

@Injectable()
export class RecoveryRevocationService implements OnModuleInit, OnModuleDestroy {
    private timer?: ReturnType<typeof setInterval>;
    private running = false;
    constructor(private prisma: PrismaService) {}
    onModuleInit() {
        this.timer = setInterval(() => { void this.process(); }, 30000);
        this.timer.unref();
        void this.process();
    }
    onModuleDestroy() { if (this.timer) clearInterval(this.timer); }
    async process() {
        if (this.running) return;
        this.running = true;
        try {
            const now = new Date();
            await this.prisma.$transaction(async tx => {
                const expired = await tx.recoveryProof.findMany({where: {expiresAt: {lt: now}}, take: 20});
                for (const proof of expired) {
                    if (proof.providerTokenCiphertext && proof.verifiedSubject) {
                        const identity = await tx.recoveryIdentity.findUnique({where: {provider_subject: {provider: proof.provider, subject: proof.verifiedSubject}}});
                        if (!identity) await queueProviderRevocation(tx, proof.provider, proof.providerTokenCiphertext);
                    }
                    await tx.recoveryProof.deleteMany({where: {id: proof.id, expiresAt: {lt: now}}});
                }
            });
            const jobs = await this.prisma.recoveryRevocation.findMany({where: {nextAttemptAt: {lte: now}}, take: 5, orderBy: {nextAttemptAt: 'asc'}});
            for (const job of jobs) {
                const claimed = await this.prisma.recoveryRevocation.updateMany({where: {id: job.id, nextAttemptAt: {lte: now}}, data: {attempts: {increment: 1}, nextAttemptAt: new Date(Date.now() + Math.min(21600000, 30000 * 2 ** Math.min(job.attempts, 10)))}});
                if (!claimed.count) continue;
                try {
                    const {token, clientId} = openProviderToken(job.tokenCiphertext);
                    const reply = await fetch('https://appleid.apple.com/auth/revoke', {method: 'POST', signal: AbortSignal.timeout(8000), body: new URLSearchParams({client_id: clientId, client_secret: appleClientSecret(clientId), token, token_type_hint: 'refresh_token'})});
                    if (reply.ok) await this.prisma.recoveryRevocation.deleteMany({where: {id: job.id}});
                } catch { /* The encrypted durable job retries without retaining user identifiers. */ }
            }
        } catch { /* Database and provider readiness are retried; no secret enters logs. */ }
        finally { this.running = false; }
    }
}
