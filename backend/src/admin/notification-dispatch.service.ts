import { reserved } from './greeting-plan';
import { randomUUID } from 'node:crypto';
import { Prisma } from '@prisma/client';
import { campaignRecipients, countCampaignRecipients, storedCampaignTarget } from './campaign-audience';
import { BadRequestException, ConflictException, Injectable, OnApplicationBootstrap, OnModuleDestroy } from '@nestjs/common';
import { PrismaService } from '../prisma.service';
import { PushService } from '../notifications/push.service';
import { RealtimeService } from '../realtime/realtime.service';

type DispatchJobStatus = 'QUEUED' | 'RUNNING' | 'DONE' | 'FAILED';

type DispatchJob = {
    id: string;
    campaignId: string;
    status: DispatchJobStatus;
    retryCount?: number;
    requeuedFromJobId?: string;
    queuedAt: string;
    startedAt?: string;
    finishedAt?: string;
    successCount: number;
    failCount: number;
    lastError?: string;
};

@Injectable()
export class NotificationDispatchService implements OnApplicationBootstrap, OnModuleDestroy {
    private readonly jobs = new Map<string, DispatchJob>();
    private isWorkerRunning = false;
    private poll?: ReturnType<typeof setInterval>;
    private readonly maxJobs = 1000;
    private readonly retentionMs = 24 * 60 * 60 * 1000;
    private lastRetrySpikeAtMs = 0;
    private readonly retrySpikeCooldownMs = 10 * 60 * 1000;

    constructor(
        private readonly prisma: PrismaService,
        private readonly realtimeService: RealtimeService,
        private readonly pushService: PushService,
    ) { }

    onApplicationBootstrap() {
        if (process.env.NODE_ENV === 'test') return;
        this.poll = setInterval(() => void this.runWorker().catch(() => null), 15000);
        this.poll.unref();
        void this.runWorker().catch(() => null);
    }

    onModuleDestroy() { clearInterval(this.poll); }

    sendGreetingOnce(token:string,title:string,body:string,remainingMs:()=>Promise<number>) {
        return this.pushService.sendCampaignOnce(token,title,body,remainingMs);
    }

    async enqueue(
        campaignId: string,
        options?: { retryCount?: number; requeuedFromJobId?: string },
    ): Promise<DispatchJob> {
        this.cleanupJobs();
        const id = randomUUID();
        const job: DispatchJob = {
            id,
            campaignId,
            status: 'QUEUED',
            retryCount: options?.retryCount ?? 0,
            requeuedFromJobId: options?.requeuedFromJobId ?? undefined,
            queuedAt: new Date().toISOString(),
            successCount: 0,
            failCount: 0,
        };
        const selected = await this.prisma.notificationCampaign.findUnique({ where: { id: campaignId } });
        if (!selected) throw new BadRequestException('Рассылка не найдена');
        if (reserved(selected.title,selected.body)) throw new ConflictException('Только по графику');
        const target = storedCampaignTarget(selected);
        const count = await countCampaignRecipients(this.prisma, target);
        if (!count.devices) throw new BadRequestException('В выбранной аудитории нет устройств с push');
        await this.createPersistentJob(job);
        this.jobs.set(id, job);
        this.runWorker().catch(() => null);
        return job;
    }

    async getJob(jobId: string): Promise<DispatchJob | null> {
        this.cleanupJobs();
        const fromDb = await this.loadJobFromDb(jobId);
        if (fromDb) {
            this.jobs.set(fromDb.id, fromDb);
            return fromDb;
        }
        return this.jobs.get(jobId) ?? null;
    }

    async listJobs(limit = 100): Promise<DispatchJob[]> {
        this.cleanupJobs();
        const safeLimit = Math.max(1, Math.min(500, Number.isFinite(limit) ? limit : 100));
        const fromDb = await this.loadJobsFromDb(safeLimit);
        if (fromDb.length > 0) {
            for (const job of fromDb) {
                this.jobs.set(job.id, job);
            }
            return fromDb;
        }
        return Array.from(this.jobs.values())
            .sort((a, b) => (b.queuedAt || '').localeCompare(a.queuedAt || ''))
            .slice(0, safeLimit);
    }

    private async runWorker() {
        if (this.isWorkerRunning) return;
        this.isWorkerRunning = true;
        try {
            while (true) {
                const row = await this.prisma.notificationDispatchJob.findFirst({
                    where: { status: 'QUEUED' }, orderBy: [{ queuedAt: 'asc' }, { id: 'asc' }],
                });
                if (!row) break;
                const startedAt = new Date();
                const claimed = await this.prisma.notificationDispatchJob.updateMany({
                    where: { id: row.id, status: 'QUEUED' }, data: { status: 'RUNNING', startedAt },
                });
                if (!claimed.count) continue;
                const job = this.mapDbJob({ ...row, status: 'RUNNING', startedAt });
                this.jobs.set(job.id, job);
                if (startedAt.getTime() - row.queuedAt.getTime() > 3600000) {
                    job.status = 'FAILED';
                    job.lastError = 'Рассылка была в очереди более часа. Заново проверьте аудиторию.';
                    job.finishedAt = startedAt.toISOString();
                    await this.updatePersistentJob(job);
                    continue;
                }
                try {
                    const result = await this.dispatchCampaign(job.campaignId, async (successCount, failCount) => {
                        job.successCount = successCount;
                        job.failCount = failCount;
                        await this.updatePersistentJob(job);
                    });
                    job.successCount = result.successCount;
                    job.failCount = result.failCount;
                    job.status = result.failCount > 0 ? 'FAILED' : 'DONE';
                    if (result.lastError) {
                        job.lastError = result.lastError;
                    }
                } catch (error: any) {
                    job.status = 'FAILED';
                    job.lastError = error?.message?.toString() ?? 'Dispatch failed';
                } finally {
                    job.finishedAt = new Date().toISOString();
                    await this.updatePersistentJob(job);
                    await this.evaluateRetrySpikeAndPublish();
                    this.cleanupJobs();
                }
            }
        } finally {
            this.isWorkerRunning = false;
        }
    }

    private async dispatchCampaign(campaignId: string, progress?: (successCount: number, failCount: number) => Promise<void>): Promise<{ successCount: number; failCount: number; lastError?: string }> {
        const campaign = await (this.prisma as any).notificationCampaign.findUnique({
            where: { id: campaignId },
        });
        if (!campaign) {
            throw new Error('Campaign not found');
        }

        if (reserved(campaign.title,campaign.body)) throw new ConflictException('Только по графику');
        const recipients = campaignRecipients(storedCampaignTarget(campaign));
        const seen = new Set<string>();
        let successCount = 0, failCount = 0;
        let cursor: string | undefined, lastError: string | undefined;
        while (true) {
            const users: { id: string; pushToken: string }[] = await this.prisma.$queryRaw(Prisma.sql`
                SELECT u.id, u."pushToken" ${recipients}
                AND NULLIF(BTRIM(u."pushToken"), '') IS NOT NULL
                ${cursor ? Prisma.sql`AND u.id > ${cursor}` : Prisma.empty}
                ORDER BY u.id ASC LIMIT 500`);
            const tokens = users.flatMap(user => {
                const token = user.pushToken?.trim();
                if (!token || seen.has(token)) return [];
                seen.add(token);
                return [token];
            });
            for (let index = 0; index < tokens.length; index += 12) {
                const batch = await Promise.all(tokens.slice(index, index + 12).map(
                    token => this.sendPushWithRetry(token, campaign.title, campaign.body),
                ));
                for (const accepted of batch) {
                    if (accepted) successCount++;
                    else failCount++;
                }
            }
            if (failCount) lastError = 'Push-сервис не принял часть уведомлений. Проверьте настройки Firebase и актуальность токенов.';
            if (tokens.length && progress) await progress(successCount, failCount);
            if (users.length < 500) break;
            cursor = users[users.length - 1].id;
        }
        if (!seen.size) throw new Error('Нет получателей с подключёнными push-уведомлениями. Рассылка не отправлена.');

        await (this.prisma as any).notificationCampaign.update({
            where: { id: campaignId },
            data: {
                isSent: successCount > 0 && failCount === 0,
                sentAt: successCount > 0 ? new Date() : null,
            },
        });

        return { successCount, failCount, lastError };
    }

    private async sendPushWithRetry(token: string, title: string, body: string): Promise<boolean> {
        for (let attempt = 1; attempt <= 3; attempt++) {
            const ok = await this.pushService.sendToToken(token, { title, body, data: { type: 'campaign' } });
            if (ok) return true;
            if (attempt < 3) await new Promise(resolve => setTimeout(resolve, attempt * 400));
        }
        return false;
    }

    private cleanupJobs() {
        const now = Date.now();
        for (const [id, job] of this.jobs.entries()) {
            const finishedAt = job.finishedAt ? new Date(job.finishedAt).getTime() : 0;
            if (finishedAt > 0 && now - finishedAt > this.retentionMs) {
                this.jobs.delete(id);
            }
        }
        if (this.jobs.size <= this.maxJobs) return;
        const sorted = Array.from(this.jobs.values()).sort((a, b) => (a.queuedAt || '').localeCompare(b.queuedAt || ''));
        const dropCount = Math.max(0, this.jobs.size - this.maxJobs);
        for (let i = 0; i < dropCount; i++) {
            this.jobs.delete(sorted[i].id);
        }
        this.cleanupPersistentJobs().catch(() => null);
    }

    private async createPersistentJob(job: DispatchJob) {
        await this.prisma.$transaction(async tx => {
            await tx.$executeRaw`SELECT id FROM "NotificationCampaign" WHERE id = ${job.campaignId} FOR UPDATE`;
            const campaign = await tx.notificationCampaign.findUnique({ where: { id: job.campaignId } });
            if (!campaign || campaign.sentAt) throw new ConflictException('Рассылка уже отправлялась');
            const existing = await tx.notificationDispatchJob.findFirst({
                where: { campaignId: job.campaignId }, orderBy: { queuedAt: 'desc' },
            });
            if (existing && (!job.requeuedFromJobId || existing.id !== job.requeuedFromJobId ||
                existing.status !== 'FAILED' || existing.successCount > 0)) {
                throw new ConflictException('Рассылка уже поставлена в очередь или выполнена');
            }
            await tx.notificationDispatchJob.create({ data: {
                id: job.id, campaignId: job.campaignId, status: job.status,
                retryCount: job.retryCount ?? 0, requeuedFromJobId: job.requeuedFromJobId ?? null,
                queuedAt: new Date(job.queuedAt), successCount: 0, failCount: 0,
            } });
        });
    }

    private async updatePersistentJob(job: DispatchJob) {
        try {
            await (this.prisma as any).notificationDispatchJob.update({
                where: { id: job.id },
                data: {
                    status: job.status,
                    startedAt: job.startedAt ? new Date(job.startedAt) : null,
                    finishedAt: job.finishedAt ? new Date(job.finishedAt) : null,
                    successCount: job.successCount,
                    failCount: job.failCount,
                    lastError: job.lastError ?? null,
                },
            });
        } catch (_) {
            // Table may be unavailable before migration; keep in-memory flow.
        }
    }

    private async loadJobFromDb(jobId: string): Promise<DispatchJob | null> {
        try {
            const row = await (this.prisma as any).notificationDispatchJob.findUnique({
                where: { id: jobId },
            });
            if (!row) return null;
            return this.mapDbJob(row);
        } catch (_) {
            return null;
        }
    }

    private async loadJobsFromDb(limit: number): Promise<DispatchJob[]> {
        try {
            const rows = await (this.prisma as any).notificationDispatchJob.findMany({
                orderBy: { queuedAt: 'desc' },
                take: limit,
            });
            return (rows as any[]).map((row) => this.mapDbJob(row));
        } catch (_) {
            return [];
        }
    }

    private mapDbJob(row: any): DispatchJob {
        return {
            id: row.id,
            campaignId: row.campaignId,
            status: row.status as DispatchJobStatus,
            retryCount: Number(row.retryCount ?? 0),
            requeuedFromJobId: row.requeuedFromJobId ?? undefined,
            queuedAt: new Date(row.queuedAt).toISOString(),
            startedAt: row.startedAt ? new Date(row.startedAt).toISOString() : undefined,
            finishedAt: row.finishedAt ? new Date(row.finishedAt).toISOString() : undefined,
            successCount: Number(row.successCount ?? 0),
            failCount: Number(row.failCount ?? 0),
            lastError: row.lastError ?? undefined,
        };
    }

    private async cleanupPersistentJobs() {
        try {
            const cutoff = new Date(Date.now() - this.retentionMs);
            await (this.prisma as any).notificationDispatchJob.deleteMany({
                where: {
                    finishedAt: { lt: cutoff },
                },
            });
        } catch (_) {
            // best-effort cleanup only
        }
    }

    private async evaluateRetrySpikeAndPublish() {
        const nowMs = Date.now();
        if (nowMs - this.lastRetrySpikeAtMs < this.retrySpikeCooldownMs) {
            return;
        }

        const recentWindowMs = 30 * 60 * 1000;
        const sinceMs = nowMs - recentWindowMs;
        const recent = (await this.listJobs(500)).filter((job) => {
            const t = new Date(job.queuedAt).getTime();
            return Number.isFinite(t) && t >= sinceMs;
        });
        const completed = recent.filter((job) => job.status === 'DONE' || job.status === 'FAILED');
        if (completed.length < 10) return;

        const failed = completed.filter((job) => job.status === 'FAILED').length;
        const retries = completed.filter((job) => (job.retryCount ?? 0) > 0).length;
        const failedRate = failed / completed.length;
        const retryRate = retries / completed.length;

        const isSpike = failedRate >= 0.35 || (failed >= 5 && retryRate >= 0.4);
        if (!isSpike) return;

        this.lastRetrySpikeAtMs = nowMs;
        this.realtimeService.publish({
            type: 'dispatch.retry.spike',
            entity: 'system',
            at: new Date(nowMs).toISOString(),
            payload: {
                windowMinutes: 30,
                completed: completed.length,
                failed,
                retries,
                failedRate: Number(failedRate.toFixed(4)),
                retryRate: Number(retryRate.toFixed(4)),
            },
        });
    }
}
